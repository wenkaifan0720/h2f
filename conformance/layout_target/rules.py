"""Rule families, specification sections and explicit authored-CSS prevalence predicates.

prop is a full match; value is searched. Defaults inherited from HTML do not count as
explicit use. All rules keep one vote per page, irrespective of the number of declarations.
"""

from dataclasses import dataclass
import re


@dataclass(frozen=True)
class Rule:
    name: str
    section: str
    prop: str
    val: str
    stage: str
    mechanism: str


def rule(name, section, prop, val, stage, mechanism):
    base = "https://drafts.csswg.org/"
    url = ("https://www.w3.org/TR/CSS21/" + section[5:]) if section.startswith("css2/") else base + section
    return Rule(name, url, prop, val, stage, mechanism)


E = "emitter lowering"
L = "css_box layout"
R = "resolver reading"
RULES = {
    "vertical": rule(
        "Vertical writing and orthogonal flow",
        "css-writing-modes-4/#block-flow",
        "writing-mode",
        "vertical|sideways",
        E,
        "Map the inline and block axes, intrinsic contributions and start edges through the inherited writing mode.",
    ),
    "bidi": rule(
        "Bidirectional flow and visual ordering",
        "css-writing-modes-4/#text-direction",
        "direction|unicode-bidi",
        "rtl|override|isolate|plaintext|embed",
        E,
        "Carry the inline direction and embedding scope through alignment, inline ordering and physical offsets.",
    ),
    "orientation": rule(
        "Upright and sideways glyph orientation",
        "css-writing-modes-4/#text-orientation",
        "text-orientation|text-combine-upright",
        "upright|sideways|all|digits",
        E,
        "Orient and combine glyphs within the vertical inline run.",
    ),
    "subgrid": rule(
        "Inherited grid tracks",
        "css-grid-2/#subgrids",
        "grid(?:-template(?:-rows|-columns)?)?",
        "subgrid",
        E,
        "Pass the inherited parent tracks and line positions through the grid item on the subgridded axis.",
    ),
    "lines": rule(
        "Named grid lines and placement",
        "css-grid-2/#line-placement",
        "grid(?:-(?:row|column|area)(?:-start|-end)?|-template(?:-rows|-columns|-areas)?)?",
        r"\[|(?:^|\s|/)\s*(?!auto\b|span\b|none\b|minmax\b|repeat\b|var\b|subgrid\b|min-content\b|max-content\b|fit-content\b)[a-z][\w-]*\s*(?:/|$)",
        E,
        "Resolve a named line or area into a track range before placing the cell.",
    ),
    "grid": rule(
        "Grid sizing and placement",
        "css-grid-2/#layout-algorithm",
        "display|grid(?:-.+)?",
        r"grid|^((?!none$).)+$",
        L,
        "Resolve track contributions, distribute remaining space and place spanning children in the resolved tracks.",
    ),
    "lanes": rule(
        "Grid lanes packing",
        "css-grid-3/#track-sizing",
        "display|grid-template-(?:rows|columns)",
        "grid-lanes|masonry",
        E,
        "The reference must activate grid-lanes before this screen measures its packing algorithm.",
    ),
    "flex": rule(
        "Flexible lengths and flex item sizing",
        "css-flexbox-1/#layout-algorithm",
        "display|flex(?:-.+)?",
        ".+",
        L,
        "Measure the flex basis and automatic minimum, freeze stretched or clamped items, then position the line.",
    ),
    "align": rule(
        "Box alignment",
        "css-align-3/#overview",
        "(?:align|justify|place)-(?:self|items|content)",
        "center|start|end|stretch|baseline|space-|safe|unsafe",
        E,
        "Choose the correct alignment container, available free space and alignment edge.",
    ),
    "abs": rule(
        "Absolute positioning and static position",
        "css-position-3/#abspos-layout",
        "position",
        "^absolute$",
        E,
        "Resolve auto insets and the static-position rectangle in the correct containing block.",
    ),
    "fixed": rule(
        "Fixed positioning",
        "css-position-3/#fixed-pos",
        "position",
        "^fixed$",
        E,
        "Use the fixed positioning containing block and the corresponding viewport offsets.",
    ),
    "sticky": rule(
        "Sticky positioning",
        "css-position-3/#sticky-pos",
        "position",
        "^sticky$",
        E,
        "Constrain the sticky box to its scrollport and containing block.",
    ),
    "relative": rule(
        "Relative positioning offsets",
        "css-position-3/#relpos",
        "position",
        "^relative$",
        E,
        "Move the painted box after normal-flow placement while preserving its original flow space.",
    ),
    "float": rule(
        "Floats, clearance and adjacent flow",
        "css2/visuren.html#floats",
        "float|clear",
        "left|right|both|inline-start|inline-end",
        L,
        "Fit a float and surrounding lines or formatting contexts into the remaining horizontal space.",
    ),
    "table": rule(
        "Table box generation and sizing",
        "css-tables-3/#table-layout-algorithm",
        "display|table-layout|border-collapse",
        "table|fixed|collapse",
        E,
        "Generate the anonymous table structure and transfer row, column and cell constraints.",
    ),
    "multi": rule(
        "Column sizing and fragmentation",
        "css-multicol-1/#column-box",
        "columns|column-count|column-width|column-fill|column-span",
        "^(?!auto$|none$).+",
        E,
        "Fragment the content across column boxes and balance their block extent.",
    ),
    "trim": rule(
        "Trimming margins at container edges",
        "css-box-4/#margin-trim",
        "margin-trim",
        "^(?!none$).+",
        E,
        "Discard the eligible margin at the requested block or inline edge.",
    ),
    "collapse": rule(
        "Collapsing block margins",
        "css2/box.html#collapsing-margins",
        "margin(?:-(?:top|bottom|block(?:-start|-end)?))?",
        "-?[1-9]|var\\(",
        E,
        "Combine adjoining block margins once across the participating parent and siblings.",
    ),
    "ratio": rule(
        "Preferred aspect ratio and size transfer",
        "css-sizing-4/#aspect-ratio",
        "aspect-ratio",
        r"[\d/]|var\(",
        E,
        "Transfer a preferred ratio through definite sizes, intrinsic contributions and min/max constraints.",
    ),
    "intrinsic": rule(
        "Intrinsic and stretch sizes",
        "css-sizing-3/#intrinsic-sizes",
        "(?:min-|max-)?(?:width|height|inline-size|block-size)|flex-basis",
        "min-content|max-content|fit-content|stretch|fill-available",
        E,
        "Choose the min-content, max-content or available-space contribution before applying constraints.",
    ),
    "percentage": rule(
        "Percentage size resolution",
        "css-sizing-3/#percentage-sizing",
        "(?:min-|max-)?(?:width|height|inline-size|block-size)|flex-basis",
        "%",
        E,
        "Resolve the percentage against the definite containing size for that axis.",
    ),
    "edges": rule(
        "Percentage margins and padding",
        "css-box-3/#padding-physical",
        "(?:margin|padding)(?:-.+)?",
        "%",
        E,
        "Compute percentage edges against the containing inline size before layout.",
    ),
    "math": rule(
        "CSS math in used lengths",
        "css-values-4/#math",
        "(?!color|background|font-family).+",
        r"\b(?:calc|min|max|clamp)\(",
        E,
        "Preserve both fixed and relative terms through constraint-dependent length evaluation.",
    ),
    "minmax": rule(
        "Used width, height and min/max constraints",
        "css-sizing-3/#sizing-properties",
        "(?:min-|max-)?(?:width|height|inline-size|block-size)",
        "^(?!initial$|inherit$).+",
        E,
        "Resolve the available size and apply minimum and maximum constraints in the applicable order.",
    ),
    "contents": rule(
        "Contents-only boxes",
        "css-display-3/#valdef-display-contents",
        "display",
        "^contents$",
        E,
        "Remove the principal box while preserving the children, inherited styles and pseudo-elements.",
    ),
    "atomic": rule(
        "Atomic inline boxes and baselines",
        "css2/visuren.html#inline-formatting",
        "display",
        "inline-(?:block|flex|grid|table)|inline (?:flow-root|flex|grid|table)",
        E,
        "Place the atomic box on the enclosing line with its intrinsic width and baseline.",
    ),
    "inline": rule(
        "Inline box generation and fragmentation",
        "css-inline-3/#inline-formatting-context",
        "display",
        "^(?:inline|inline flow)$",
        E,
        "Retain each inline fragment and baseline across mixed block and inline children.",
    ),
    "block": rule(
        "Block formatting and normal flow",
        "css2/visuren.html#block-formatting",
        "display",
        "^(block|flow-root|block flow)$",
        E,
        "Carry the block formatting context, including anonymous boxes, across normal-flow siblings.",
    ),
    "overflow": rule(
        "Scroll containers, overflow and clipping",
        "css-overflow-3/#overflow-properties",
        "overflow(?:-[xy]|-block|-inline)?",
        "scroll|auto|hidden|clip",
        E,
        "Determine scrollable overflow, clipping edges and the child's available size.",
    ),
    "clamp": rule(
        "Block ellipsis and line clamping",
        "css-overflow-4/#line-clamp",
        "(?:-webkit-)?line-clamp|max-lines|block-ellipsis",
        r"^(?!none$).+",
        E,
        "Limit content at the final allowed line and place the ellipsis at its inline end.",
    ),
    "contain": rule(
        "Containment and intrinsic size substitution",
        "css-contain-2/#contain-property",
        "contain|content-visibility|contain-intrinsic(?:-.+)?",
        "^(?!none$|visible$).+",
        E,
        "Apply the contained axes and substitute the specified intrinsic size during measurement.",
    ),
    "space": rule(
        "White-space processing and wrapping",
        "css-text-3/#white-space-processing",
        "white-space(?:-collapse)?|text-wrap(?:-mode|-style)?",
        "pre|nowrap|break-spaces|preserve|balance|pretty|stable",
        L,
        "Collapse or preserve spaces, tabs and segment breaks, then fit the resulting runs to the line.",
    ),
    "hyphens": rule(
        "Language-specific automatic hyphenation",
        "css-text-3/#hyphenation",
        "hyphens",
        "^auto$",
        R,
        "Carry the effective content language through the reader and apply the appropriate hyphenation dictionary.",
    ),
    "ellipsis": rule(
        "Inline overflow ellipsis",
        "css-overflow-4/#text-overflow",
        "text-overflow",
        "^(?!clip$).+",
        E,
        "Replace overflowing inline content with the specified overflow marker.",
    ),
    "break": rule(
        "Soft wrap opportunities and word breaking",
        "css-text-3/#line-breaking",
        "word-break|overflow-wrap|word-wrap|line-break|hyphens",
        "^(?!normal$|initial$|none$).+",
        L,
        "Choose break opportunities inside or between words and shape the resulting line fragments.",
    ),
    "justify": rule(
        "Text alignment and justification",
        "css-text-3/#justification",
        "text-align|text-align-last|text-justify",
        "justify|distribute|inter-word|inter-character|match-parent|^(?:start|end|center)$",
        E,
        "Align the final line and distribute justification space at eligible opportunities.",
    ),
    "spacing": rule(
        "Letter and word spacing",
        "css-text-3/#spacing",
        "letter-spacing|word-spacing",
        "^(?!normal$|0(?:px|em)?$).+",
        L,
        "Include spacing in glyph advances, intrinsic size and the final inline edge.",
    ),
    "tab": rule(
        "Tab stops",
        "css-text-3/#tab-size-property",
        "tab-size",
        "^(?!initial$).+",
        L,
        "Advance each preserved tab to the next stop relative to the line start.",
    ),
    "indent": rule(
        "Indentation and hanging punctuation",
        "css-text-3/#text-indent-property",
        "text-indent|hanging-punctuation",
        "^(?!none$|0(?:px|em)?$).+",
        E,
        "Offset the eligible lines and allow hanging punctuation at the correct edge.",
    ),
    "transform": rule(
        "Text case transformation",
        "css-text-3/#text-transform-property",
        "text-transform",
        "^(?!none$).+",
        E,
        "Transform the characters under the language and casing rules before shaping.",
    ),
    "vertical-align": rule(
        "Inline baseline alignment",
        "css-inline-3/#alignment-baseline-property",
        "vertical-align|alignment-baseline",
        "^(?!normal$).+",
        E,
        "Align the inline box or replaced element against the appropriate line-box baseline.",
    ),
    "text": rule(
        "Line boxes and font metrics",
        "css-inline-3/#line-height-property",
        "font|font-size|font-family|line-height",
        ".+",
        L,
        "Shape the run and determine the glyph baseline and line-box ascent and descent.",
    ),
    "ruby": rule(
        "Ruby annotation layout",
        "css-ruby-1/#ruby-layout",
        "display|ruby-position|ruby-align",
        "ruby|over|under|inter-character|space-",
        E,
        "Pair annotation boxes with their bases and account for their extent on the line.",
    ),
    "marker": rule(
        "List markers",
        "css-lists-3/#markers",
        "display|list-style(?:-type|-position|-image)?",
        "list-item|disc|decimal|inside|outside|url\\(",
        E,
        "Generate and place the marker relative to the list item's content box.",
    ),
    "replaced": rule(
        "Sizing and fitting replaced content",
        "css-images-3/#sizing",
        "object-fit|object-position",
        "^(?!initial$).+",
        E,
        "Use the image or other replaced content's natural dimensions, CSS constraints and object positioning.",
    ),
    "image-asset": rule(
        "Image resource binding",
        "css-images-3/#sizing",
        "object-fit|object-position|background(?:-image)?",
        r"cover|contain|scale-down|url\(",
        R,
        "Bind the decoded source image and its natural size to the asset consumed by the emitted widget.",
    ),
    "control": rule(
        "Form control appearance and intrinsic size",
        "css-ui-4/#appearance-switching",
        "(?:-webkit-)?appearance|accent-color",
        "^(?!initial$).+",
        E,
        "Match the control's native appearance, intrinsic metrics and content alignment.",
    ),
    "border": rule(
        "Border painting",
        "css-backgrounds-3/#borders",
        "border(?:-(?:top|right|bottom|left))?(?:-style)?",
        "solid|double|dotted|dashed|outset|groove|ridge|inset",
        E,
        "Paint each border strip with the declared style, thickness and join.",
    ),
    "outline": rule(
        "Outlines",
        "css-ui-4/#outline-props",
        "outline(?:-.+)?",
        "^(?!none$|0$).+",
        E,
        "Paint the outline around the border edges at the specified offset.",
    ),
    "background": rule(
        "Background painting and positioning",
        "css-backgrounds-3/#backgrounds",
        "background(?:-.+)?",
        "^(?!none$|transparent$).+",
        E,
        "Paint the correct layer, positioning area and clipping edge behind the element.",
    ),
    "radius": rule(
        "Rounded corners",
        "css-backgrounds-3/#corners",
        "border(?:-.+)?-radius",
        "[1-9]|var\\(",
        E,
        "Fit the corner radii and clip backgrounds and borders against the resulting curve.",
    ),
    "shadow": rule(
        "Box shadows",
        "css-backgrounds-3/#box-shadow",
        "box-shadow",
        "^(?!none$).+",
        E,
        "Position, spread and blur the shadow with the box geometry.",
    ),
    "decoration": rule(
        "Text decoration",
        "css-text-decor-3/#line-decoration",
        "text-decoration(?:-.+)?",
        "underline|line-through|overline|wavy|dotted|dashed",
        E,
        "Propagate and position text decoration on the affected inline boxes.",
    ),
    "opacity": rule(
        "Group opacity",
        "css-color-4/#transparency",
        "opacity",
        r"^(?!1(?:\.0*)?$|100%$).+",
        E,
        "Composite the box and its descendants with the stated opacity.",
    ),
    "stack": rule(
        "Stacking and painting order",
        "css2/zindex.html#painting-order",
        "z-index",
        "^(?!auto$).+",
        E,
        "Paint in stacking-context order, including negative positioned layers.",
    ),
}


# A property and a keyword must be tested together for display-based algorithms.
def matches(rule_id, prop, value):
    if rule_id == "justify" and prop == "text-align":
        return value in ("justify", "justify-all")
    if rule_id == "grid" and prop == "display":
        return value in ("grid", "inline-grid", "inline grid", "block grid")
    if rule_id == "flex" and prop == "display":
        return value in ("flex", "inline-flex", "inline flex", "block flex", "-webkit-box")
    r = RULES[rule_id]
    return bool(re.fullmatch(r.prop, prop) and re.search(r.val, value, re.I))
