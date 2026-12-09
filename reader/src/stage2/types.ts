// Stage 2 output contract: h2f.styled-source/0.2
// Matches R/p0/stage2.schema.json ($id: "urn:h2f:styled-source:0.2").

export interface Span {
  resource: string;
  bytes: [number, number];
}

export interface TextSegment {
  utf16: [number, number];
  source: Span;
}

export type NodeOrigin =
  | { kind: "source"; span: Span }
  | { kind: "parser"; rule: string; anchor: Span };

export interface ResourceIntrinsics {
  width: number;
  height: number;
  ratio: number;
}

export interface Resource {
  id: string;
  uri: string;
  sha256: string | null;
  mediaType: string;
  state: "ready" | "pending" | "missing" | "failed";
  intrinsics: ResourceIntrinsics | null;
}

export interface ProfileFont {
  family: string;
  resource: string;
  weight: string;
  style: string;
}

export interface Profile {
  id: string;
  defaults: string;
  uaSheets: string[];
  environmentRegistry: string;
  documentMode: "no-quirks" | "limited-quirks" | "quirks";
  language: string;
  timeline: string;
  fonts: ProfileFont[];
}

export interface TreeScope {
  id: string;
  root: string;
  host: string | null;
  parent: string | null;
}

export interface ElementAttribute {
  namespace: string | null;
  name: string;
  value: string;
  span: Span;
}

interface NodeBase {
  id: string;
  treeScope: string;
  parent: string | null;
  children: string[];
  composedParent: string | null;
  composedChildren: string[];
  origin: NodeOrigin;
}

export interface DocumentNode extends NodeBase {
  kind: "document";
}

export interface DoctypeNode extends NodeBase {
  kind: "doctype";
  name: string;
}

export interface ElementNode extends NodeBase {
  kind: "element";
  namespace: string;
  name: string;
  attributes: ElementAttribute[];
}

export interface TextNode extends NodeBase {
  kind: "text";
  text: string;
  map: TextSegment[];
}

export interface CommentNode extends NodeBase {
  kind: "comment";
  text: string;
}

export interface ShadowRootNode extends NodeBase {
  kind: "shadowRoot";
  host: string;
  mode: "open" | "closed";
}

export type Stage2Node =
  | DocumentNode
  | DoctypeNode
  | ElementNode
  | TextNode
  | CommentNode
  | ShadowRootNode;

export type SheetOrigin = "ua" | "user" | "author" | "hint" | "animation" | "transition";

export interface StyleSheetRecord {
  id: string;
  resource: string;
  span: Span;
  baseURI: string;
  scope: string;
  origin: SheetOrigin;
  order: number;
  layerOrder: string[];
}

export interface RuleRecord {
  id: string;
  sheet: string;
  span: Span;
  selectorText: string;
}

export interface DeclarationRecord {
  id: string;
  sheet: string;
  rule: string;
  span: Span;
  tokens: string;
  property: string;
  selector: string;
  specificity: [number, number, number];
  important: boolean;
  encapsulation: string;
  layer: string | null;
  scopeRoot: string | null;
  scopeProximity: number | null;
  attached: string;
  order: number;
  when: string;
  expandedFrom: string | null;
}

export type ComparisonOp = "=" | ">=" | ">" | "<=" | "<" | "boolean" | "matches";

export type Predicate =
  | { kind: "constant"; value: boolean | "unknown" }
  | { kind: "media"; feature: string; comparison: ComparisonOp; operand: string | null }
  | {
      kind: "container";
      feature: string;
      comparison: ComparisonOp;
      operand: string | null;
      subject: string;
      name: string | null;
      type: "size" | "style" | "scroll-state" | "anchored";
      axes: string[];
      request: string;
    }
  | { kind: "supports"; test: string; profile: string }
  | { kind: "state"; owner: string; name: string; argument: string | null }
  | { kind: "timeline"; owner: string; feature: string; input: string }
  | { kind: "environment"; name: string; input: string }
  | { kind: "tree"; subject: string; selector: string }
  | { kind: "all"; operands: string[] }
  | { kind: "any"; operands: string[] }
  | { kind: "negation"; operand: string }
  | { kind: "layout-eligibility"; origin: string; pseudo: string; operation: string; producer: string };

export interface ConditionRecord {
  id: string;
  test: Predicate;
  span: Span | null;
  reads: string[];
}

export type ValueExpression =
  | { kind: "literal"; css: string }
  | { kind: "tokens"; css: string }
  | { kind: "read"; input: string; axis: string | null; fallback: string | null }
  | { kind: "variable"; binding: string; useSpan: Span; fallback: string | null }
  | { kind: "function"; operator: string; args: string[] }
  | { kind: "choice"; when: string; yes: string; no: string }
  | { kind: "inherit"; origin: string; property: string }
  | { kind: "initial"; property: string; profile: string };

export interface ValueRecord {
  id: string;
  dimension: string;
  percentageBasis: string | null;
  expression: ValueExpression;
}

export interface StyleCandidate {
  when: string;
  declaration: string;
  specified: string;
  computed: string;
  bindings: string[];
  rowIds: string[];
}

export interface PropertyCandidates {
  name: string;
  candidates: StyleCandidate[];
}

export interface StyleRecord {
  origin: string;
  inheritFrom: string | null;
  properties: PropertyCandidates[];
}

export interface VariableUse {
  origin: string;
  property: string;
  span: Span;
}

export interface VariableBinding {
  id: string;
  scope: string;
  element: string;
  name: string;
  declaration: string;
  condition: string;
  registration: string | null;
  inheritsFrom: string | null;
  computed: string;
  dependsOn: string[];
  uses: VariableUse[];
  failure: string | null;
}

export interface PropertyRegistration {
  id: string;
  name: string;
  scope: string;
  span: Span;
  syntax: string;
  inherits: boolean;
  initial: string | null;
}

export interface PseudoContentItem {
  kind: "text" | "counter" | "quote" | "image" | "attr" | "other";
  value: string;
  span: Span;
}

export interface PseudoRecord {
  id: string;
  origin: string;
  name: string;
  arguments: Span[];
  eligible: string;
  slot: "before" | "after" | "marker" | "overlay" | "control-part" | "fragment" | "other";
  content: PseudoContentItem[];
}

export interface EnvironmentInput {
  id: string;
  family: string;
  name: string;
  origin: string | null;
  snapshot: string | number | boolean | null;
}

export interface RequestKeyInputs {
  styleVersion: string;
  overlayVersions: string;
  availableInline: string;
  availableBlock: string;
  axes: string;
  percentageBasis: string;
  exclusionSpace: string;
  exclusions: string;
  fragmentainer: string;
  sizingPass: string;
  environmentSnapshot: string;
  historyVersions: string;
  dependencyVersions: string;
}

export interface LayoutRequest {
  id: string;
  environment: string;
  origin: string;
  operation: string;
  basis: {
    search: string;
    name: string | null;
    type: string;
    edge: string;
    axis: string;
  };
  pass: string;
  absent: "unknown" | "indefinite" | "invalid" | "fallback";
  reads: string[];
  keyInputs: RequestKeyInputs;
}

export interface ProvisionalUse {
  rowId: string;
  stage: number;
  origin: string;
  span: Span;
  field: string;
  action: string;
  dependencyPath: string[];
}

export interface RememberedOwner {
  id: string;
  documentGeneration: string;
  sourceOwner: string;
  kind: string;
  subkey: string;
  eventInputs: string[];
  commit: string;
  dispose: string;
}

export interface OverlayRecord {
  id: string;
  pseudo: string;
  argument: string | null;
  sourceOwner: string;
  styleOrigin: string;
  styleRef: string;
  inheritance: {
    kind: "originating-element" | "overlay-chain" | "highlight-chain";
    source: string;
    parentOverlay: string | null;
  };
  eligibleWhen: string;
  selectorConditions: string[];
  declarations: { id: string; order: number }[];
  rowIds: string[];
  rangeProducer: "line-formatter" | "letter-formatter" | "column-formatter" | "external-range-owner" | "scroll-formatter";
  consumer: "restyle-and-refit" | "paint-only" | "marker-association";
  rememberedOwner: string | null;
}

export interface StyledSource {
  format: "h2f.styled-source/0.2";
  profile: Profile;
  document: string;
  resources: Resource[];
  scopes: TreeScope[];
  nodes: Stage2Node[];
  sheets: StyleSheetRecord[];
  rules: RuleRecord[];
  declarations: DeclarationRecord[];
  conditions: ConditionRecord[];
  values: ValueRecord[];
  styles: StyleRecord[];
  bindings: VariableBinding[];
  registrations: PropertyRegistration[];
  pseudos: PseudoRecord[];
  inputs: EnvironmentInput[];
  requests: LayoutRequest[];
  provisionalUses: ProvisionalUse[];
  rememberedOwners: RememberedOwner[];
  overlays: OverlayRecord[];
}

export type DefaultsTable = Record<string, { initial: string; inherits: boolean }>;
