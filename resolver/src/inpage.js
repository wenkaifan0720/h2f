// Evaluated in the page (plain JS, no imports). Defines window.__h2f.
(() => {
  const PIC_PREFIX = "http://h2f.local/__h2f/pic/";
  const BOARD_ID = "h2f-board";
  const SKIP_TAGS = new Set(["script", "style", "noscript", "template", "meta", "link", "title", "head", "base"]);
  // (v2.5) fallback content is left out with its subtree: the children of these are never drawn (video, audio, meter
  // and progress keep them out of the flat tree; canvas and iframe draw their own pixels), nor an object's while it
  // draws its data (its contents have no box)
  const FALLBACK_HOSTS = new Set(["video", "audio", "canvas", "iframe", "meter", "progress"]);
  const fallbackHosts = new Set(); // ids whose children were left out
  function dropsFallback(el) {
    if (FALLBACK_HOSTS.has(el.localName)) return true;
    if (el.localName !== "object") return false;
    const r = document.createRange();
    r.selectNodeContents(el);
    return el.getClientRects().length > 0 && r.getClientRects().length === 0;
  }
  const ATTRS = ["src", "alt", "href", "role", "aria-label", "title", "name", "type", "value", "placeholder", "checked", "disabled",
    // (v2) form controls
    "selected", "multiple", "readonly", "required", "rows", "cols", "min", "max", "step", "maxlength", "size", "for",
    // (v2.1) the class list, table spans, a details or dialog shown open
    "class", "colspan", "rowspan", "open",
    // (v2.5) declarative openers and their options
    "popover", "popovertarget", "popovertargetaction", "commandfor", "command", "closedby", "low", "high", "optimum",
    // (v2.5) a video's poster (a picture)
    "poster"];
  // (v2.5) progress, meter and output are controls too
  const CONTROL_TAGS = new Set(["input", "textarea", "select", "button", "progress", "meter", "output", "video", "audio"]);
  const TEXTUAL_INPUT = new Set(["text", "search", "url", "tel", "email", "password", "number"]);
  const ICON_ATTRS = ["name", "size", "color", "weight"];
  const TEXT_PROPS = [
    "font-family", "font-size", "font-weight", "font-style", "font-stretch", "line-height", "color",
    "letter-spacing", "word-spacing", "white-space", "white-space-collapse", "text-wrap-mode", "text-wrap-style",
    "font-variation-settings", "font-feature-settings", "font-variant-numeric", "font-variant-caps",
    "font-variant-ligatures", "font-kerning", "font-optical-sizing", "font-synthesis", "text-align", "text-align-last",
    "text-transform", "text-indent", "text-shadow", "text-rendering", "-webkit-font-smoothing", "overflow-wrap",
    "word-break", "line-break", "hyphens", "tab-size", "direction", "writing-mode", "visibility",
    "-webkit-text-stroke-width", "-webkit-text-stroke-color", "-webkit-text-fill-color",
  ];
  // A shorthand's longhands that it resets to their initial value, which add nothing when no other declaration set
  // them (absent = initial; none of these is inherited). Values as Chrome serialises them.
  const RESET = {
    "border-image-source": "none", "border-image-slice": "100%", "border-image-width": "1", "border-image-outset": "0",
    "border-image-repeat": "stretch",
    "background-image": "none", "background-position-x": "0%", "background-position-y": "0%", "background-size": "auto",
    "background-repeat": "repeat", "background-attachment": "scroll", "background-origin": "padding-box",
    "background-clip": "border-box",
    "outline-color": "currentcolor", "outline-style": "none", "outline-width": "medium",
    "mask-image": "none", "mask-position": "0% 0%", "mask-size": "auto", "mask-repeat": "repeat", "mask-origin": "border-box",
    "mask-clip": "border-box", "mask-composite": "add", "mask-mode": "match-source",
    "text-decoration-color": "currentcolor", "text-decoration-style": "solid", "text-decoration-thickness": "auto",
    "list-style-image": "none",
    "column-rule-color": "currentcolor", "column-rule-style": "none", "column-rule-width": "medium",
    "transition-behavior": "normal", "transition-delay": "0s", "transition-timing-function": "ease",
    "animation-delay": "0s", "animation-direction": "normal", "animation-fill-mode": "none", "animation-iteration-count": "1",
    "animation-play-state": "running", "animation-timing-function": "ease", "animation-timeline": "auto",
    "animation-range-start": "normal", "animation-range-end": "normal", "animation-composition": "replace",
  };
  const SVG_PAINT = ["fill", "fill-opacity", "fill-rule", "stroke", "stroke-width", "stroke-opacity", "stroke-linecap",
    "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "clip-rule", "visibility"];
  const SVG_TEXT = ["font-family", "font-size", "font-weight", "font-style", "letter-spacing", "text-anchor", "dominant-baseline"];
  const SVG_SHAPES = new Set(["path", "circle", "rect", "ellipse", "line", "polyline", "polygon", "text", "tspan", "textpath", "use", "image"]);

  const fmt = (x) => {
    const r = Math.round(x * 10000) / 10000;
    return String(Object.is(r, -0) ? 0 : r);
  };
  // (v2.2) a design bench page's pictures (/api/runs/<run>/pictures/<id>, absolute or not) are picture:<id> too
  const BENCH_PIC = /(?:https?:\/\/[^\s"'()]*?)?\/api\/runs\/[^/\s"'()]+\/pictures\/([0-9a-zA-Z_-]+)(?:\?[^\s"'()]*)?/g;
  const unPic = (s) => (typeof s === "string" ? s.split(PIC_PREFIX).join("picture:").replace(BENCH_PIC, "picture:$1") : s);

  // (v2.2) a host page's own board (the design bench's #board, named by the resolver): its one child is the root too
  function board() { return document.getElementById(BOARD_ID) || (window.__h2fBoardId ? document.getElementById(window.__h2fBoardId) : null); }
  function rootEl() {
    const b = board();
    if (b) {
      const kids = [...b.children];
      if (kids.length !== 1) throw new Error("the board holds " + kids.length + " elements, not one root");
      return kids[0];
    }
    return document.documentElement;
  }

  // ------------------------------------------------------------------------------------------ ids
  function stamp() {
    const root = rootEl();
    let n = 0;
    fallbackHosts.clear();
    const walk = (el) => {
      if (SKIP_TAGS.has(el.localName)) return;
      const id = "e" + n++;
      el.setAttribute("data-h2f-id", id);
      if (el.localName === "svg") return; // an svg's inside is its markup, not elements
      if (dropsFallback(el)) return void fallbackHosts.add(id);
      for (const kid of el.children) walk(kid);
    };
    walk(root);
    return { count: n, rootTag: root.localName };
  }
  const byId = (id) => document.querySelector('[data-h2f-id="' + id + '"]');

  // ------------------------------------------------------------------------------------------ values
  // Split a value into url()/string pieces (left alone) and the rest.
  function mapOutsideUrls(value, fn) {
    let out = "", i = 0;
    const re = /url\(\s*(?:"[^"]*"|'[^']*'|[^)]*)\s*\)|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/gi;
    let m;
    while ((m = re.exec(value))) {
      out += fn(value.slice(i, m.index)) + m[0];
      i = m.index + m[0].length;
    }
    return out + fn(value.slice(i));
  }

  // var() substitution against an element's computed custom properties (fallbacks honoured, nested resolved).
  function resolveVars(value, cs) {
    const r = substVars(value, cs, 0);
    // (M4) an empty custom property (Tailwind's --tw-*: ;) substitutes nothing: the gaps it leaves collapse; a value
    // that is nothing at all is invalid at computed time like a missing one
    return r === null ? "" : /^\s*$/.test(r) ? "" : r === value ? r : r.replace(/\s{2,}/g, " ").trim();
  }
  // custom properties the element's computed style has, an empty one included (getPropertyValue gives "" for both)
  const customCache = new WeakMap();
  function hasCustom(cs, name) {
    let s = customCache.get(cs);
    if (!s) {
      s = new Set();
      for (let i = 0; i < cs.length; i++) if (cs[i].startsWith("--")) s.add(cs[i]);
      customCache.set(cs, s);
    }
    return s.has(name);
  }
  // var() substituted from the element's computed custom properties; null when the value is invalid at computed-value
  // time: a var() whose property has no value and no fallback (or a fallback that is itself invalid), anywhere in it
  function substVars(value, cs, depth) {
    if (!/var\(/i.test(value) || depth > 20) return value;
    let out = "", i = 0;
    const lower = value.toLowerCase();
    while (i < value.length) {
      const at = lower.indexOf("var(", i);
      if (at < 0) { out += value.slice(i); break; }
      if (at > 0 && /[\w-]/.test(value[at - 1])) { out += value.slice(i, at + 4); i = at + 4; continue; }
      out += value.slice(i, at);
      let d = 0, j = at + 3;
      for (; j < value.length; j++) {
        if (value[j] === "(") d++;
        else if (value[j] === ")") { d--; if (d === 0) break; }
      }
      const inner = value.slice(at + 4, j);
      const comma = (() => { let dd = 0; for (let k = 0; k < inner.length; k++) { const c = inner[k]; if (c === "(") dd++; else if (c === ")") dd--; else if (c === "," && dd === 0) return k; } return -1; })();
      const name = (comma < 0 ? inner : inner.slice(0, comma)).trim();
      const fallback = comma < 0 ? null : inner.slice(comma + 1).trim();
      let got = cs.getPropertyValue(name).trim();
      got = envCustom(name, got) ?? got;
      if (!got && !hasCustom(cs, name)) {
        if (fallback === null) return null;
        got = substVars(fallback, cs, depth + 1);
        if (got === null) return null;
      }
      out += got;
      i = j + 1;
    }
    return substVars(out, cs, depth + 1);
  }

  // (M5, FORMAT v2.3) env() kept as written. A shorthand holding env() is pending substitution in the CSSOM, as with var():
  // its longhands read "", and the whole declaration was lost (pulse-fitness: .main { padding: 18px 16px calc(96px +
  // env(safe-area-inset-bottom)) } at 390). Each env(…) stands in as a sentinel length while Chrome expands the
  // declaration, and is written back into each longhand (envBack). null when there is none.
  const envSentinel = (k) => (0.1234 + (k + 1) / 1e6).toFixed(6) + "vmin";
  function envOut(value) {
    if (!/\benv\(/i.test(value)) return null;
    const map = new Map();
    let out = "", i = 0;
    const lower = value.toLowerCase();
    while (i < value.length) {
      const at = lower.indexOf("env(", i);
      if (at < 0) { out += value.slice(i); break; }
      if (at > 0 && /[\w-]/.test(value[at - 1])) { out += value.slice(i, at + 4); i = at + 4; continue; }
      out += value.slice(i, at);
      let d = 0, j = at + 3;
      for (; j < value.length; j++) {
        if (value[j] === "(") d++;
        else if (value[j] === ")") { d--; if (d === 0) break; }
      }
      const s = envSentinel(map.size);
      map.set(s, value.slice(at, j + 1).replace(/\s+/g, " "));
      out += s;
      i = j + 1;
    }
    return { value: out, map };
  }
  function envBack(v, map) {
    if (!map || typeof v !== "string") return v;
    for (const [s, t] of map) v = v.split(s).join(t);
    return v;
  }
  // (M5) env() in a custom property (--safe-top: env(safe-area-inset-top, 0px)): Chrome computes the property to the
  // value env() gives here (0px), so the env() text, from the one declaration of that property holding env(), stands in
  // for a computed value equal to what that text computes to. null: not such a property, or not that value
  let envDecls = null;
  const envComputed = new Map();
  function envCustom(name, computed) {
    if (!envDecls) {
      const seen = new Map();
      const walk = (rules) => {
        for (const r of rules) {
          if (r.style) for (let i = 0; i < r.style.length; i++) {
            const p = r.style[i];
            if (!p.startsWith("--")) continue;
            const v = r.style.getPropertyValue(p).trim();
            if (/\benv\(/i.test(v)) { if (!seen.has(p)) seen.set(p, new Set()); seen.get(p).add(v.replace(/\s+/g, " ")); }
          }
          if (r instanceof CSSImportRule) { try { if (r.styleSheet) walk(r.styleSheet.cssRules); } catch (e) { /* cross-origin */ } }
          else if (r.cssRules) walk(r.cssRules);
        }
      };
      for (const s of document.styleSheets) { try { walk(s.cssRules); } catch (e) { /* cross-origin */ } }
      envDecls = new Map([...seen].filter(([, vs]) => vs.size === 1).map(([p, vs]) => [p, [...vs][0]]));
    }
    const text = envDecls.get(name);
    if (!text) return null;
    if (!envComputed.has(text)) {
      const p = document.createElement("h2f-probe");
      p.style.setProperty("--h2f-env", text);
      document.documentElement.appendChild(p);
      envComputed.set(text, getComputedStyle(p).getPropertyValue("--h2f-env").trim());
      p.remove();
    }
    return envComputed.get(text) === computed.trim() ? text : null;
  }
  // a longhand that took the sentinel through a calc() Chrome simplified (merged with another vmin term) lost it
  const envLost = (v, map) => !!map && /vmin/.test(v) && ![...map.keys()].some((s) => v.includes(s));

  // (v2.1) the custom property a value that is one var() takes its value from (through a fallback chain that is var()s), or
  // null: a value with anything around its var(), or a fallback that is a value itself, names none
  function varSource(value, cs, depth) {
    const v = value.trim();
    if (depth > 20 || !/^var\(/i.test(v) || v[v.length - 1] !== ")") return null;
    let d = 0, j = 3;
    for (; j < v.length; j++) {
      if (v[j] === "(") d++;
      else if (v[j] === ")") { d--; if (d === 0) break; }
    }
    if (j !== v.length - 1) return null;
    const inner = v.slice(4, j);
    let comma = -1;
    for (let k = 0, dd = 0; k < inner.length; k++) {
      const c = inner[k];
      if (c === "(") dd++;
      else if (c === ")") dd--;
      else if (c === "," && dd === 0) { comma = k; break; }
    }
    const name = (comma < 0 ? inner : inner.slice(0, comma)).trim();
    if (cs.getPropertyValue(name).trim() || hasCustom(cs, name)) return name;
    return comma < 0 ? null : varSource(inner.slice(comma + 1), cs, depth + 1);
  }

  // em/rem to px. emBase: the font-size em counts in (the parent's for font-size itself).
  // (M5, FORMAT v2.4) and every other length unit but the viewport's and %: in, cm, mm, Q, pt, pc by their fixed
  // ratios; ex, ch, cap, ic, lh (and rex, rch, rcap, ric, rlh) measured in the element's own font (ctx.el: the parent's
  // for font-size, and for lh in line-height; the root's for the r- forms), inside calc(), min(), max(), clamp() too.
  const ABS_UNIT = { in: 96, cm: 96 / 2.54, mm: 96 / 25.4, q: 96 / 101.6, pt: 4 / 3, pc: 16 };
  const UNIT_RE = /(?<![\w.-])(-?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(rem|em|in|cm|mm|q|pt|pc|rex|ex|rch|ch|rcap|cap|ric|ic|rlh|lh)\b/gi;
  const UNIT_ANY = /\d(?:r?em|in|cm|mm|q|pt|pc|r?ex|r?ch|r?cap|r?ic|r?lh)\b/i;
  // px in one unit of a font-relative length for an element, in the condition it is in now: a probe in it (its font
  // and line height inherited, whatever the author's rules say) takes 100 of them as its width. memo: one call's
  function unitPx(el, unit, memo) {
    const key = (el === document.documentElement ? "r:" : "e:") + unit;
    if (memo.has(key)) return memo.get(key);
    const p = document.createElement("h2f-probe");
    p.style.cssText = "position:absolute;visibility:hidden;display:block;box-sizing:content-box;min-width:0;max-width:none;" +
      "height:0;padding:0;border:0;margin:0;font:inherit;font-size-adjust:inherit;line-height:inherit;width:100" + unit;
    el.appendChild(p);
    const v = parseFloat(getComputedStyle(p).width) / 100;
    p.remove();
    const out = Number.isFinite(v) ? v : null;
    memo.set(key, out);
    return out;
  }
  // a string's text left as it is (content: "2in")
  function outsideStrings(s, fn) {
    let out = "", at = 0;
    for (let i = 0; i < s.length; i++) {
      const c = s[i];
      if (c !== '"' && c !== "'") continue;
      let j = i + 1;
      while (j < s.length && s[j] !== c) j += s[j] === "\\" ? 2 : 1;
      out += fn(s.slice(at, i)) + s.slice(i, j + 1);
      at = i = j + 1;
      i--;
    }
    return out + fn(s.slice(at));
  }
  function absolutize(value, emBase, remBase, ctx) {
    if (!UNIT_ANY.test(value)) return value;
    const memo = new Map();
    return mapOutsideUrls(value, (s) => outsideStrings(s, (t) => t.replace(UNIT_RE, (all, num, unit) => {
      const u = unit.toLowerCase(), n = parseFloat(num);
      if (u === "rem") return fmt(n * remBase) + "px";
      if (u === "em") return fmt(n * emBase) + "px";
      if (u in ABS_UNIT) return fmt(n * ABS_UNIT[u]) + "px";
      const el = ctx && ctx.el;
      if (!el) return all;
      const root = u[0] === "r";
      const base = root ? u.slice(1) : u;
      const parent = ctx.lh === "font-size" || (ctx.lh === "line-height" && base === "lh");
      const at = root ? document.documentElement : parent ? el.parentElement || el : el;
      const k = unitPx(at, base, memo);
      return k === null ? all : fmt(n * k) + "px";
    })));
  }

  // The initial value of a longhand as Chrome computes it (a probe with all:initial), for list items CSSOM writes as
  // "initial" (an implicit layer of a multi-layer background, mask, transition or animation shorthand).
  let probe = null;
  const initialCache = new Map();
  function initialOf(lh) {
    if (initialCache.has(lh)) return initialCache.get(lh);
    if (!probe) {
      probe = document.createElement("div");
      probe.setAttribute("style", "all:initial");
      document.documentElement.appendChild(probe);
    }
    const v = getComputedStyle(probe).getPropertyValue(lh);
    initialCache.set(lh, v);
    return v;
  }
  function splitTop(value) {
    const out = [];
    let d = 0, at = 0;
    for (let i = 0; i < value.length; i++) {
      const c = value[i];
      if (c === "(") d++;
      else if (c === ")") d--;
      else if (c === "," && d === 0) { out.push(value.slice(at, i).trim()); at = i + 1; }
    }
    out.push(value.slice(at).trim());
    return out;
  }
  function fixListInitial(lh, value) {
    if (!/\binitial\b/.test(value) || !value.includes(",")) return value;
    const items = splitTop(value);
    if (!items.includes("initial")) return value;
    return items.map((x) => (x === "initial" ? initialOf(lh) : x)).join(", ");
  }

  const scratch = document.createElement("div");
  const expandCache = new Map();
  // A declaration as Chrome's longhands, in Chrome's serialisation. [] when Chrome rejects it.
  function expand(name, value) {
    const key = name + "||" + value;
    let got = expandCache.get(key);
    if (got) return got;
    const st = scratch.style;
    st.cssText = "";
    st.setProperty(name, value);
    got = [];
    for (let k = 0; k < st.length; k++) {
      const lh = st[k];
      got.push([lh, fixListInitial(lh, st.getPropertyValue(lh))]);
    }
    expandCache.set(key, got);
    return got;
  }

  const px = (s) => parseFloat(s) || 0;

  // A logical longhand as the physical one it sets for this element's writing mode and direction, so the two share one
  // cascade slot (a later logical declaration overrides an earlier physical one and the other way round) and style holds
  // physical longhands only.
  function physical(lh, cs) {
    if (!/block|inline|-(start|end)-/.test(lh)) return lh;
    const wm = cs.writingMode || "horizontal-tb";
    const rtl = cs.direction === "rtl";
    const vertical = !wm.startsWith("horizontal");
    const lr = wm.endsWith("lr");
    const side = {
      "block-start": vertical ? (lr ? "left" : "right") : "top",
      "block-end": vertical ? (lr ? "right" : "left") : "bottom",
      "inline-start": vertical ? (rtl ? "bottom" : "top") : rtl ? "right" : "left",
      "inline-end": vertical ? (rtl ? "top" : "bottom") : rtl ? "left" : "right",
    };
    const dim = (axis) => ((axis === "block") !== vertical ? "height" : "width");
    let m;
    if ((m = /^(margin|padding|scroll-margin|scroll-padding)-(block|inline)-(start|end)$/.exec(lh))) return m[1] + "-" + side[m[2] + "-" + m[3]];
    if ((m = /^inset-(block|inline)-(start|end)$/.exec(lh))) return side[m[1] + "-" + m[2]];
    if ((m = /^border-(block|inline)-(start|end)-(width|style|color)$/.exec(lh))) return "border-" + side[m[1] + "-" + m[2]] + "-" + m[3];
    if ((m = /^(min-|max-)?(block|inline)-size$/.exec(lh))) return (m[1] || "") + dim(m[2]);
    if ((m = /^contain-intrinsic-(block|inline)-size$/.exec(lh))) return "contain-intrinsic-" + dim(m[1]);
    if ((m = /^overflow-(block|inline)$/.exec(lh))) return dim(m[1]) === "height" ? "overflow-y" : "overflow-x";
    if ((m = /^border-(start|end)-(start|end)-radius$/.exec(lh))) {
      const pair = [side["block-" + m[1]], side["inline-" + m[2]]];
      const v = pair.find((s) => s === "top" || s === "bottom"), h = pair.find((s) => s === "left" || s === "right");
      return "border-" + v + "-" + h + "-radius";
    }
    return lh;
  }

  // A browser-default value the emitter cannot read (internal keywords, system colours, attr()): Chrome's computed value.
  const UA_OPAQUE = /-webkit-|-internal-|\battr\(|\b(buttonface|buttontext|buttonborder|canvas|canvastext|field|fieldtext|linktext|visitedtext|activetext|highlight|highlighttext|graytext|mark|marktext|selecteditem|selecteditemtext|accentcolor|accentcolortext)\b/i;

  // The winners among an element's declarations. cands: [{name, value, important, origin: 'ua'|'attr'|'author', order}]
  function winners(el, cands, pseudo, given) {
    // given: (v2.5) a control part's computed style and its parent's, from CDP (a UA shadow node is out of the page's reach)
    const cs = given ? given.cs : getComputedStyle(el, pseudo || null);
    const parent = pseudo ? el : (el.parentElement || el);
    const parentCs = given ? given.parentCs : getComputedStyle(parent);
    const parentSize = px(parentCs.fontSize);
    const ownSize = px(cs.fontSize);
    const remBase = px(getComputedStyle(document.documentElement).fontSize);
    const best = new Map();
    const count = new Map();
    const nonReset = new Map(); // candidates per longhand that are not a shorthand's implicit reset to the initial value
    const unresolved = [];
    const envLostIn = []; // (M5) longhands whose env() Chrome merged into a calc: Chrome's value written
    // (v2) `all: <keyword>`: every candidate it beats is gone (direction, unicode-bidi and custom properties excepted);
    // revert / revert-layer go back to the browser's defaults, which stay candidates. For initial / inherit / unset each
    // longhand a beaten candidate set gets the keyword itself, at the all declaration's place, so its winner is Chrome's
    // value (an input with all:unset is display inline, not the browser's inline-block).
    const allDecls = cands.filter((c) => c.name === "all");
    if (allDecls.length) {
      const rankOf = (c) => (c.important ? (c.origin === "ua" ? 3 : 2) : (c.origin === "ua" ? 0 : 1));
      const top = allDecls.reduce((a, b) => (rankOf(b) > rankOf(a) || (rankOf(b) === rankOf(a) && b.order > a.order) ? b : a));
      const kw = top.value.trim().toLowerCase();
      const r = rankOf(top);
      const reset = new Set();
      cands = cands.filter((c) => {
        if (c === top || c.name.startsWith("--") || c.name === "direction" || c.name === "unicode-bidi") return c !== top;
        const beaten = rankOf(c) < r || (rankOf(c) === r && c.order < top.order);
        if (!beaten) return c.name !== "all";
        if (/^revert/.test(kw)) return c.origin === "ua";
        if (c.name !== "all") for (const [lh] of expand(c.name, "initial")) if (lh !== "direction" && lh !== "unicode-bidi") reset.add(lh);
        return false;
      });
      if (/^(initial|inherit|unset)$/.test(kw)) for (const lh of reset) cands.push({ name: lh, value: kw, important: top.important, origin: top.origin, order: top.order });
    }
    for (const c of cands) {
      if (c.name.startsWith("--")) continue;
      let value = c.value;
      let invalidAtComputed = false;
      const src = /var\(/i.test(value) ? varSource(value, cs, 0) : null;
      if (/var\(/i.test(value)) {
        value = resolveVars(value, cs);
        // a var() with nothing to give: the declaration still wins, and its property computes as unset (css-variables)
        if (!value) { unresolved.push(c.name); value = "unset"; invalidAtComputed = true; }
      }
      const env = envOut(value);
      if (env) value = env.value;
      let longs = expand(c.name, value);
      let opaque = false;
      // a browser-default declaration an author sheet may not write (font: -webkit-small-control): its longhands, computed
      if (!longs.length && c.origin === "ua") { longs = expand(c.name, "initial"); opaque = true; }
      if (!longs.length) { if (/var\(/i.test(c.value)) unresolved.push(c.name); continue; }
      const shorthand = !(longs.length === 1 && longs[0][0] === c.name);
      const rank = c.important ? (c.origin === "ua" ? 3 : 2) : (c.origin === "ua" ? 0 : 1);
      for (const [lh0, v0] of longs) {
        const lh = physical(lh0, cs);
        count.set(lh, (count.get(lh) || 0) + 1);
        const computed = opaque || (c.origin === "ua" && (UA_OPAQUE.test(v0) || v0 === ""));
        if (!(shorthand && !computed && !invalidAtComputed && (RESET[lh] === v0 || /^initial$/i.test(v0)))) nonReset.set(lh, (nonReset.get(lh) || 0) + 1);
        const prev = best.get(lh);
        if (prev && (prev.rank > rank || (prev.rank === rank && prev.order > c.order))) continue;
        // (v2) light-dark() depends on the element's colour scheme, like var() on its custom properties: Chrome's value
        const schemed = /\blight-dark\(/i.test(v0);
        let v = computed || schemed ? cs.getPropertyValue(lh) : absolutize(v0, lh === "font-size" ? parentSize : ownSize, remBase, { el, lh });
        if (env) {
          if (envLost(v, env.map)) { envLostIn.push(lh); v = cs.getPropertyValue(lh); }
          else v = envBack(v, env.map);
        }
          // (v2.1) the custom property it came from: the whole value one var(), and for a shorthand only a longhand that is that value
        const from = src && !invalidAtComputed && (!shorthand || v0.trim() === value.trim()) ? src : null;
        best.set(lh, { value: v, rank, order: c.order, origin: c.origin, implicit: shorthand && !computed && !schemed && !invalidAtComputed, src: from });
      }
    }
    const style = {};
    const vars = {};
    const sorted = [...best.entries()].sort((a, b) => a[1].order - b[1].order);
    for (const [lh, w] of sorted) {
      if (w.value === "") continue;
      const keyword = /^(initial|inherit|unset|revert|revert-layer)$/i.test(w.value);
      // a shorthand's implicit reset to the initial value, with no candidate giving the longhand anything else, adds nothing
      if (w.implicit && RESET[lh] === w.value && !nonReset.get(lh)) continue;
      // A shorthand's implicit 'initial' with no rival adds nothing when absent gives the same value: initial for a
      // property that is not inherited (= what Chrome computed), the parent's for one that is.
      if (w.implicit && !nonReset.get(lh) && keyword && w.value.toLowerCase() === "initial" && cs.getPropertyValue(lh) === parentCs.getPropertyValue(lh)) continue;
      // a CSS-wide keyword that won is what Chrome computed from it
      style[lh] = keyword ? cs.getPropertyValue(lh) : unPic(IMAGE_PROPS.has(lh) && /url\(/i.test(w.value) ? urlsResolved(w.value, cs.getPropertyValue(lh)) : w.value);
      if (w.src && !keyword) vars[lh] = w.src;
    }
    return { style, unresolved, vars, envLostIn };
  }

  // (M5, FORMAT v2.4) url() images in these properties, each address as Chrome resolved it (against the sheet that wrote
  // it): the n-th url() of the value takes the n-th of Chrome's computed value, or the computed value when they differ.
  // url(#id) stays. The resolver turns each address into a picture.
  const IMAGE_PROPS = new Set(["background-image", "list-style-image", "border-image-source", "mask-image", "-webkit-mask-image",
    "mask-border-source", "-webkit-mask-box-image-source", "content"]);
  const URL_TOKEN = /url\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)\s"']*))\s*\)/gi;
  function urlsResolved(value, computed) {
    const mine = [...value.matchAll(URL_TOKEN)];
    if (!mine.length || mine.every((m) => (m[1] ?? m[2] ?? m[3] ?? "").startsWith("#"))) return value;
    const theirs = [...String(computed || "").matchAll(URL_TOKEN)].map((m) => m[1] ?? m[2] ?? m[3] ?? "");
    if (theirs.length !== mine.length) return computed || value;
    let i = 0;
    return value.replace(URL_TOKEN, (all, a, b, c) => {
      const t = theirs[i++];
      return (a ?? b ?? c ?? "").startsWith("#") ? all : 'url("' + t.replace(/"/g, "%22") + '")';
    });
  }

  function textOf(cs) {
    const t = {};
    for (const p of TEXT_PROPS) {
      const v = cs.getPropertyValue(p);
      if (v !== "") t[p] = v;
    }
    // the WebKit text paints only where they say something color does not
    if (t["-webkit-text-stroke-width"] === "0px") delete t["-webkit-text-stroke-color"];
    if (t["-webkit-text-fill-color"] === t.color) delete t["-webkit-text-fill-color"];
    return t;
  }

  // A whitespace-only run is kept when Chrome draws it here, or when it sits between inline-level content of a parent
  // laid out in lines: at a line break it has no width at this width, yet another width (no wrap there) draws it.
  // Runs between block or flex children are dropped (FORMAT).
  // (M4) whitespace runs another range's width keeps (scanWs there, before the base build): kept at the base width too,
  // so a run between children that are blocks here and inline in a range is in the tree (fleuron at 1440)
  const wideWs = new Set();
  function scanWs() {
    let n = 0;
    const walker = document.createTreeWalker(document.documentElement, NodeFilter.SHOW_TEXT);
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      if (wideWs.has(t) || t.data === "" || t.data.trim() !== "" || !t.parentElement?.hasAttribute("data-h2f-id")) continue;
      if (keepText(t)) { wideWs.add(t); n++; }
    }
    return n;
  }

  function keepText(node) {
    const data = node.data;
    if (data.trim() !== "") return true;
    if (data === "") return false;
    if (wideWs.has(node)) return true;
    const r = document.createRange();
    r.selectNodeContents(node);
    for (const q of r.getClientRects()) if (q.width > 0) return true;
    const parent = node.parentElement;
    if (!parent || /^(inline-)?(flex|grid)$|^none$|^contents$/.test(getComputedStyle(parent).display)) return false;
    const inlineLevel = (n) => {
      if (!n) return false;
      if (n.nodeType === 3) return n.data.trim() !== "";
      if (n.nodeType !== 1 || !n.hasAttribute("data-h2f-id")) return false;
      const s = getComputedStyle(n);
      return s.display.startsWith("inline") && s.position !== "absolute" && s.position !== "fixed" && s.float === "none";
    };
    return inlineLevel(node.previousSibling) && inlineLevel(node.nextSibling);
  }

  // (v2.5) content whose text the layout makes (quotes, counters, attr()): the text is what Chrome drew, which the
  // resolver reads from its layout (drawn: by pseudo id); strings alone are read here
  const DRAWN = /\b(?:open-quote|close-quote|counters?\(|attr\()/i;
  const layoutDrawn = (cs) => !!cs.content && DRAWN.test(cs.content.replace(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/g, ""));
  function pseudoContent(cs, pid, drawn) {
    const c = cs.content;
    if (!c || c === "none" || c === "normal") return null;
    if (pid && drawn && typeof drawn[pid] === "string" && layoutDrawn(cs)) return { text: drawn[pid] };
    let text = "";
    const re = /"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'/g;
    let m;
    while ((m = re.exec(c))) text += (m[1] ?? m[2]).replace(/\\([0-9a-fA-F]{1,6})\s?/g, (_a, h) => String.fromCodePoint(parseInt(h, 16))).replace(/\\(.)/g, "$1");
    return { text };
  }
  // the ::before/::after whose text needs the layout (drawn by Chrome, not written as strings), and (v2.5) every
  // list item's ::marker (the resolver keeps those Chrome lays out)
  function drawnPseudos() {
    const out = [];
    for (const el of document.querySelectorAll("[data-h2f-id]")) {
      const id = el.getAttribute("data-h2f-id");
      for (const which of ["before", "after"]) {
        const pcs = getComputedStyle(el, "::" + which);
        if (pcs.display !== "none" && layoutDrawn(pcs)) out.push(id + "::" + which);
      }
      if (getComputedStyle(el).display.includes("list-item")) out.push(id + "::marker");
    }
    return out;
  }
  // (v2.5) whether Chrome draws a ::marker for el now: a list item with a list-style type or image, or marker content
  function markerDrawn(el) {
    const cs = getComputedStyle(el);
    if (!cs.display.includes("list-item")) return false;
    if (cs.listStyleType !== "none" || cs.listStyleImage !== "none") return true;
    const c = getComputedStyle(el, "::marker").content;
    return !!c && c !== "normal" && c !== "none";
  }
  // (v2.5) the list-style types Chrome paints as shapes, not glyphs
  const SYMBOLS = new Set(["disc", "circle", "square", "disclosure-open", "disclosure-closed"]);
  function markerOf(el, id, cs, cands, drawn) {
    const pid = id + "::marker";
    if (!drawn || typeof drawn[pid] !== "string") return null;
    const mcs = getComputedStyle(el, "::marker");
    const pw = winners(el, cands || [], "::marker");
    const p = { id: pid, tag: "::marker", name: null, attrs: {}, style: pw.style, ...(Object.keys(pw.vars).length ? { vars: pw.vars } : {}), position: cs.listStylePosition === "inside" ? "inside" : "outside", children: [], states: {}, ranges: [] };
    const own = mcs.content && mcs.content !== "normal";
    const img = !own && cs.listStyleImage && cs.listStyleImage !== "none" ? /url\(\s*["']?([^"')]+)["']?\s*\)/.exec(cs.listStyleImage) : null;
    if (img && drawn[pid] === "") p.attrs.src = unPic(img[1]);
    else if (!own && SYMBOLS.has(cs.listStyleType)) p.symbol = cs.listStyleType;
    else p.children = [{ text: drawn[pid] }];
    p.text = textOf(mcs);
    return p;
  }

  // ------------------------------------------------------------------------------------------ svg
  // (v2.2) which paints inside an svg follow the svg element's own computed color: for a moment the svg's color is a
  // probe value (transitions off), and whatever changes with it is written currentColor. Skipped when no paint inside
  // has the svg's color now (an icon in literal colours).
  const PROBE = "rgb(1, 2, 3)";
  const TRACKED = ["fill", "stroke", "stop-color", "flood-color", "lighting-color", "color"];
  function colorTracking(svg, src) {
    const own = getComputedStyle(svg).color;
    const none = src.map(() => new Set());
    if (!src.some((el) => { const cs = getComputedStyle(el); return TRACKED.some((p) => cs.getPropertyValue(p) === own); })) return none;
    const sheet = document.createElement("style");
    sheet.textContent = "[data-h2f-probe],[data-h2f-probe] *{transition:none!important}";
    (document.head || document.documentElement).appendChild(sheet);
    const keepStyle = svg.getAttribute("style");
    svg.setAttribute("data-h2f-probe", "");
    getComputedStyle(svg).color;
    svg.style.setProperty("color", PROBE, "important");
    const out = src.map((el) => { const cs = getComputedStyle(el); return new Set(TRACKED.filter((p) => cs.getPropertyValue(p) === PROBE)); });
    if (keepStyle === null) svg.removeAttribute("style");
    else svg.setAttribute("style", keepStyle);
    getComputedStyle(svg).color;
    svg.removeAttribute("data-h2f-probe");
    sheet.remove();
    return out;
  }
  function svgMarkup(svg) {
    const clone = svg.cloneNode(true);
    const src = [svg, ...svg.querySelectorAll("*")];
    const dst = [clone, ...clone.querySelectorAll("*")];
    const tracks = colorTracking(svg, src);
    for (let i = 0; i < src.length; i++) {
      const s = src[i], d = dst[i];
      const cs = getComputedStyle(s);
      const tag = s.localName.toLowerCase();
      const color = cs.color;
      const track = tracks[i];
      // currentColor stays where this element's color is the svg's own (v2.2); elsewhere it is resolved
      const cur = track.has("color") ? "currentColor" : color;
      for (const a of [...d.attributes]) {
        if (/currentcolor/i.test(a.value)) d.setAttribute(a.name, a.value.replace(/currentcolor/gi, cur));
      }
      if (SVG_SHAPES.has(tag)) {
        for (const p of SVG_PAINT) {
          let v = cs.getPropertyValue(p);
          if (!v) continue;
          if (p === "visibility" && v === "visible") continue;
          if ((p === "fill-opacity" || p === "stroke-opacity") && v === "1") continue;
          if (p === "stroke-miterlimit" && v === "4") continue;
          if (p === "stroke-dasharray" && v === "none") continue;
          if (p === "stroke-dashoffset" && v === "0px") continue;
          if ((p === "clip-rule" || p === "fill-rule") && v === "nonzero" && !d.hasAttribute(p)) continue;
          v = v.replace(/url\("([^"]*)"\)/g, "url($1)");
          if (p === "stroke-width" || p === "stroke-dashoffset") v = v.replace(/px$/, "");
          if (p === "stroke-dasharray") v = v.replace(/px/g, "");
          if ((p === "fill" || p === "stroke") && track.has(p)) v = "currentColor";
          d.setAttribute(p, v);
        }
        if (tag === "text" || tag === "tspan" || tag === "textpath") {
          for (const p of SVG_TEXT) {
            const v = cs.getPropertyValue(p);
            if (v) d.setAttribute(p, p === "font-size" ? v.replace(/px$/, "") : v);
          }
        }
      }
      if (tag === "stop") {
        d.setAttribute("stop-color", track.has("stop-color") ? "currentColor" : cs.getPropertyValue("stop-color"));
        const so = cs.getPropertyValue("stop-opacity");
        if (so && so !== "1") d.setAttribute("stop-opacity", so);
      }
      if (tag === "use" && !track.has("color") && color) {
        d.setAttribute("color", color);
      }
      for (const a of [...d.attributes]) {
        if (a.name.startsWith("data-h2f-")) d.removeAttribute(a.name);
      }
      const st = d.getAttribute("style");
      if (st && /currentcolor/i.test(st)) d.setAttribute("style", st.replace(/currentcolor/gi, cur));
      // an empty style the page's state handling left (transitions finished by hand) says nothing
      if (d.getAttribute("style") === "") d.removeAttribute("style");
    }
    svgCssLast = svgCss ? svgAuthor(svg, src, clone, dst, tracks) : null;
    if (!clone.getAttribute("xmlns")) clone.setAttribute("xmlns", "http://www.w3.org/2000/svg");
    return unPic(clone.outerHTML);
  }
  // (v2.5) svg markup carries author CSS: a renderer that knows no CSS, given the markup alone, draws what Chrome draws.
  // The markup as written so far is copied into a shadow root under a host with all: initial (no page sheet reaches it,
  // nothing is inherited from the page; style attributes and <style> text are taken out of the copy). Where Chrome's
  // computed value on the page differs from the copy's, the value is written as an attribute. Inherited paint is compared
  // on the elements that draw (the others pass it on, and those are compared themselves); the rest on every descendant.
  // The transform: inverse(parent CTM) x CTM, compared with the transform attribute. A nested svg keeps x, y and viewBox;
  // elements in defs, symbol, clipPath, mask, pattern, marker and gradients aren't drawn in place, so they keep their
  // transform attribute (counted where CSS moves them); their presentation properties are written as anywhere else.
  const SVG_INHERITED = ["fill", "fill-opacity", "fill-rule", "stroke", "stroke-width", "stroke-opacity", "stroke-dasharray",
    "stroke-dashoffset", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "visibility"];
  const SVG_OWN = ["opacity", "display", "stop-color", "stop-opacity"];
  const SVG_GEOMETRY = { cx: ["circle", "ellipse"], cy: ["circle", "ellipse"], r: ["circle"], rx: ["ellipse", "rect"], ry: ["ellipse", "rect"],
    x: ["rect", "image", "svg", "foreignobject", "use"], y: ["rect", "image", "svg", "foreignobject", "use"],
    width: ["rect", "image", "svg", "foreignobject", "use"], height: ["rect", "image", "svg", "foreignobject", "use"], d: ["path"] };
  const SVG_UNDRAWN = new Set(["defs", "symbol", "clippath", "mask", "pattern", "marker", "lineargradient", "radialgradient", "filter"]);
  const SVG_NO_TRANSFORM = new Set(["svg", "tspan", "textpath", "stop", "title", "desc", "metadata", "style", "script"]);
  const TRANSFORM_STYLE = ["transform", "transform-origin", "transform-box", "translate", "rotate", "scale"];
  let svgCss = true;
  let svgCssLast = null;
  function svgNum(n) { const v = Math.round(n * 1e6) / 1e6; return String(Object.is(v, -0) ? 0 : v); }
  function svgValue(p, v, track) {
    v = v.replace(/url\("([^"]*)"\)/g, "url($1)");
    if ((p === "fill" || p === "stroke") && track.has(p)) return "currentColor";
    if (p === "stroke-width" || p === "stroke-dashoffset") return v.replace(/px$/, "");
    if (p === "stroke-dasharray") return v.replace(/px/g, "");
    if (p === "d") { const m = /^path\("(.*)"\)$/.exec(v); return m ? m[1] : null; }
    if (p in SVG_GEOMETRY) return /^-?[\d.e+-]+px$/.test(v) ? v.replace(/px$/, "") : v;
    return v;
  }
  function svgAuthor(svg, src, clone, dst, tracks) {
    const stats = { props: 0, transform: 0, names: new Set(), skipped: 0, undrawnTransform: 0 };
    const bare = clone.cloneNode(true);
    const bs = [bare, ...bare.querySelectorAll("*")];
    for (const b of bs) {
      b.removeAttribute("style");
      if (b.localName === "style") b.textContent = "";
    }
    const host = document.createElement("h2f-bare");
    host.setAttribute("data-h2f-probe", "");
    host.setAttribute("style", "all: initial !important; position: absolute !important; left: -99999px !important; top: 0 !important; width: 0 !important; height: 0 !important; overflow: hidden !important; contain: strict !important");
    const root = host.attachShadow({ mode: "open" });
    root.appendChild(bare);
    document.documentElement.appendChild(host);
    try {
      for (let i = 1; i < src.length; i++) {
        const s = src[i], d = dst[i], b = bs[i];
        const tag = s.localName.toLowerCase();
        let undrawn = false;
        for (let a = s; a && a !== svg; a = a.parentElement) if (SVG_UNDRAWN.has(a.localName.toLowerCase())) { undrawn = true; break; }
        const cs = getComputedStyle(s), bcs = getComputedStyle(b);
        const props = [...(SVG_SHAPES.has(tag) ? SVG_INHERITED : []), ...SVG_OWN.filter((p) => tag === "stop" || !p.startsWith("stop-")), ...Object.keys(SVG_GEOMETRY).filter((p) => SVG_GEOMETRY[p].includes(tag))];
        for (const p of props) {
          const v = cs.getPropertyValue(p), bv = bcs.getPropertyValue(p);
          if (!v || v === bv) continue;
          if ((p === "display" || p === "visibility") && (v === "none") === (bv === "none") && (v === "visible") === (bv === "visible")) continue;
          if ((p === "fill" || p === "stroke") && tracks[i].has(p) && d.getAttribute(p) === "currentColor") continue;
          const w = svgValue(p, v, tracks[i]);
          if (w === null || d.getAttribute(p) === w) continue;
          d.setAttribute(p, w);
          stats.props++;
          stats.names.add(p);
        }
        // (lead, 11-30) content not drawn in place keeps its transform attribute; where CSS moves it, it is counted
        if (undrawn) {
          if (!SVG_NO_TRANSFORM.has(tag) && ["transform", "translate", "rotate", "scale", "transform-origin", "transform-box"].some((p) => cs.getPropertyValue(p) !== bcs.getPropertyValue(p))) stats.undrawnTransform++;
          continue;
        }
        if (SVG_NO_TRANSFORM.has(tag) || cs.display === "none" || typeof s.getScreenCTM !== "function") continue;
        const par = s.parentElement;
        const c = s.getScreenCTM(), pc = par && typeof par.getScreenCTM === "function" ? par.getScreenCTM() : null;
        if (!c || !pc) { stats.skipped++; continue; }
        let m = DOMMatrix.fromMatrix(pc).inverse().multiply(DOMMatrix.fromMatrix(c));
        if ([m.a, m.b, m.c, m.d, m.e, m.f].some((n) => !Number.isFinite(n))) { stats.skipped++; continue; }
        // Chrome's `<use>.getScreenCTM()` already excludes the `x`/`y` attributes (SVG 2 §5.6),
        // so `m` is solely the CSS/attribute transform without subtracting `x`/`y`.
        const at = b.transform && b.transform.baseVal && b.transform.baseVal.numberOfItems ? b.transform.baseVal.consolidate().matrix : null;
        const a = at ? DOMMatrix.fromMatrix(at) : new DOMMatrix();
        const near = (x, y) => Math.abs(x - y) <= 1e-4 * Math.max(1, Math.abs(x), Math.abs(y));
        if (near(m.a, a.a) && near(m.b, a.b) && near(m.c, a.c) && near(m.d, a.d) && near(m.e, a.e) && near(m.f, a.f)) continue;
        d.setAttribute("transform", "matrix(" + [m.a, m.b, m.c, m.d, m.e, m.f].map(svgNum).join(" ") + ")");
        if (d.hasAttribute("style")) {
          for (const p of TRANSFORM_STYLE) d.style.removeProperty(p);
          if (!d.getAttribute("style").trim()) d.removeAttribute("style");
        }
        stats.transform++;
        stats.names.add("transform");
      }
    } finally {
      host.remove();
    }
    return stats;
  }
  // (v2.5) which stamped svgs the author-CSS pass changes (the pages a re-resolve has to reach), with what it writes
  function svgReach() {
    const out = {};
    const keep = svgCss;
    try {
      for (const el of document.querySelectorAll("svg[data-h2f-id]")) {
        if (el.parentElement && el.parentElement.closest("svg")) continue;
        svgCss = false;
        const before = svgMarkup(el);
        svgCss = true;
        const after = svgMarkup(el);
        const st = svgCssLast;
        if (before !== after || st.undrawnTransform) out[el.getAttribute("data-h2f-id")] = { changed: before !== after, props: st.props, transform: st.transform, names: [...st.names], skipped: st.skipped, undrawnTransform: st.undrawnTransform };
      }
    } finally {
      svgCss = keep;
    }
    return out;
  }
  // (v2.2) the longest transition an svg's inside carries (its descendants'), as the four longhands, or null
  function svgTransition(svg) {
    let best = null, most = 0;
    const secs = (v) => (/ms$/.test(v) ? parseFloat(v) / 1000 : parseFloat(v) || 0);
    for (const el of svg.querySelectorAll("*")) {
      const cs = getComputedStyle(el);
      const dur = splitTop(cs.transitionDuration), del = splitTop(cs.transitionDelay), prop = splitTop(cs.transitionProperty), fn = splitTop(cs.transitionTimingFunction);
      for (let k = 0; k < prop.length; k++) {
        const t = secs(dur[k % dur.length]) + secs(del[k % del.length]);
        if (t > most && secs(dur[k % dur.length]) > 0) {
          most = t;
          best = { "transition-property": prop[k], "transition-duration": dur[k % dur.length], "transition-timing-function": fn[k % fn.length], "transition-delay": del[k % del.length] };
        }
      }
    }
    return best;
  }
  // (v2.2) svgs by id: their markup now (a condition holding), and the transition inside them
  function svgOf(ids) {
    const out = {};
    for (const id of ids) {
      const el = document.querySelector('[data-h2f-id="' + id + '"]');
      if (el && el.localName === "svg") out[id] = { svg: svgMarkup(el), transition: svgTransition(el) };
    }
    return out;
  }

  // ------------------------------------------------------------------------------------------ the tree
  // (v1.2) style holds the browser's own default winners too: absent means initial or inherited.
  // raw: {id: {cands, pseudo: {before: cands, after: cands}}}
  // opts.allText: every element's computed text (a range pass diffs it against the base's, whatever the text rule says
  // at that width: a parent turned flex blockifies a child whose inherited font still changed)
  // (v2) what a form control holds that its CSS does not: kind, current value, checkedness, options
  function controlOf(el, tag) {
    const kind = tag === "input" ? (el.type || "text") : tag;
    // (v2.5) from the DOM properties (pages set them in script); a progress with no value is indeterminate (null)
    if (tag === "progress") return { kind, value: el.position === -1 ? null : el.value, max: el.max };
    if (tag === "meter") return { kind, value: el.value, min: el.min, max: el.max, low: el.low, high: el.high, optimum: el.optimum };
    if (tag === "output") return { kind, value: el.value ?? "" };
    if (tag === "video" || tag === "audio") return { kind, controls: !!el.controls };
    const c = { kind, value: el.value ?? "", disabled: el.matches(":disabled") };
    if (kind === "checkbox" || kind === "radio") { c.checked = !!el.checked; c.indeterminate = !!el.indeterminate; }
    if (tag === "textarea" || (tag === "input" && TEXTUAL_INPUT.has(kind))) c.placeholder = el.getAttribute("placeholder");
    if (tag === "select") {
      c.options = [...el.options].map((o) => ({ value: o.value, label: o.label, selected: o.selected, disabled: o.disabled }));
      c.selectedLabel = el.selectedOptions && el.selectedOptions[0] ? el.selectedOptions[0].label : "";
    }
    return c;
  }

  // (v2) @starting-style rules (CDP does not list them): selector and declarations, where the rule applies now
  function startingRules() {
    const out = [];
    const nest = (sel, parent) => splitTop(sel).map((x) => (x.includes("&") ? x.replace(/&/g, ":is(" + parent + ")") : ":is(" + parent + ") " + x)).join(", ");
    const walk = (list, parent, inStart, applies) => {
      for (const r of list) {
        const t = r.constructor.name;
        if (t === "CSSStyleRule") {
          const sel = parent ? nest(r.selectorText, parent) : r.selectorText;
          if (inStart && applies && r.style.cssText) out.push({ sel, text: r.style.cssText });
          if (r.cssRules && r.cssRules.length) walk(r.cssRules, sel, inStart, applies);
        } else if (t === "CSSNestedDeclarations") {
          if (inStart && applies && parent) out.push({ sel: parent, text: r.style.cssText });
        } else if (t === "CSSStartingStyleRule") walk(r.cssRules, parent, true, applies);
        else if (t === "CSSMediaRule") walk(r.cssRules, parent, inStart, applies && matchMedia(r.media.mediaText).matches);
        else if (t === "CSSSupportsRule" || t === "CSSLayerBlockRule" || t === "CSSContainerRule") walk(r.cssRules, parent, inStart, applies);
        else if (t === "CSSImportRule") { try { if (r.styleSheet) walk(r.styleSheet.cssRules, parent, inStart, applies && (!r.media || !r.media.mediaText || matchMedia(r.media.mediaText).matches)); } catch (e) { /* cross-origin */ } }
      }
    };
    for (const s of document.styleSheets) {
      try { walk(s.cssRules, null, false, !s.media || !s.media.mediaText || matchMedia(s.media.mediaText).matches); } catch (e) { /* cross-origin */ }
    }
    return out;
  }
  function declsOfText(text) {
    const out = [];
    let depth = 0, q = null, start = 0;
    for (let i = 0; i <= text.length; i++) {
      const c = text[i];
      if (q) { if (c === "\\") i++; else if (c === q) q = null; continue; }
      if (c === '"' || c === "'") q = c;
      else if (c === "(") depth++;
      else if (c === ")") depth--;
      else if ((c === ";" && depth === 0) || i === text.length) {
        const d = text.slice(start, i).trim();
        start = i + 1;
        const k = d.indexOf(":");
        if (k > 0) {
          let value = d.slice(k + 1).trim();
          const important = /!\s*important\s*$/i.test(value);
          out.push({ name: d.slice(0, k).trim().toLowerCase(), value: value.replace(/\s*!\s*important\s*$/i, ""), important });
        }
      }
    }
    return out;
  }

  // (v2.5) a control part's style by the element rule (winning declarations as longhands, var() resolved, em/rem and the
  // v2.4 units in px, the rest as written), from the candidates CDP matched on its UA shadow node and the computed styles
  // CDP gives for it and its parent; only the longhands an author rule declares. The host stands in for the part where a
  // unit is measured on an element (ex, ch, cap, lh, ...).
  function pairsCs(pairs) {
    const m = new Map(pairs);
    const cs = { length: pairs.length, getPropertyValue: (n) => m.get(n) ?? "", fontSize: m.get("font-size") || "16px", writingMode: m.get("writing-mode") || "horizontal-tb", direction: m.get("direction") || "ltr" };
    pairs.forEach(([n], i) => { cs[i] = n; });
    return cs;
  }
  function partStyle(hostId, cands, own, parent, authored) {
    const el = byId(hostId);
    if (!el) return {};
    const cs = pairsCs(own);
    const { style } = winners(el, cands, null, { cs, parentCs: pairsCs(parent) });
    const mine = new Set();
    for (const [n, v] of authored) for (const [lh] of expand(n, v)) mine.add(physical(lh, cs));
    const out = {};
    for (const k of Object.keys(style).sort()) if (mine.has(k)) out[k] = style[k];
    return out;
  }

  // (v2.5) a shot of one element's box with the rest of the page hidden: its rect in page coordinates, then shotDone
  let shotSheet = null;
  function shotPrep(id) {
    const el = byId(id);
    if (!el) return null;
    shotSheet = document.createElement("style");
    shotSheet.setAttribute("data-h2f-own", "");
    shotSheet.textContent = '[data-h2f-id] { visibility: hidden !important; transition: none !important; } html, body { background: none !important; } ' +
      '[data-h2f-id="' + id + '"], [data-h2f-id="' + id + '"] * { visibility: visible !important; }';
    (document.head || document.documentElement).appendChild(shotSheet);
    const b = el.getBoundingClientRect();
    return { x: b.left + scrollX, y: b.top + scrollY, width: b.width, height: b.height };
  }
  function shotDone() {
    if (shotSheet) shotSheet.remove();
    shotSheet = null;
    void document.body.offsetHeight;
    for (const a of document.getAnimations()) if (typeof CSSTransition !== "undefined" && a instanceof CSSTransition) { try { a.finish(); } catch (e) { a.cancel(); } }
  }

  // the whitelisted attributes as page.json writes them
  function attrsOf(el) {
    const attrs = {};
    for (const a of ATTRS) if (el.hasAttribute(a)) attrs[a] = unPic(el.getAttribute(a));
    // (M5, FORMAT v2.4) an img with srcset or in a <picture>: the candidate Chrome drew
    if (el.localName === "img" && el.currentSrc && (el.hasAttribute("srcset") || (el.parentElement && el.parentElement.localName === "picture"))) attrs.src = unPic(el.currentSrc);
    return attrs;
  }

  // The browser helper has no imports. Keep this predicate in step with
  // reader/src/jsx/events.ts, including argument paths and forwarding hops.
  function eventBinding(binding) {
    const args = (list) => Array.isArray(list) && list.every((a) => a && typeof a.type === "string");
    return binding && typeof binding.callback === "string" && ["click", "change", "submit"].includes(binding.event) &&
      args(binding.args) && Array.isArray(binding.hops) &&
      binding.hops.every((h) => h && typeof h.owner === "string" && typeof h.prop === "string" && args(h.args));
  }

  function build(raw, opts) {
    const allText = !!(opts && opts.allText);
    const drawn = (opts && opts.pseudoText) || null;
    const notes = [];
    const starting = startingRules();
    const states = new Map(), controls = new Map(), actors = new Map();
    const node = (el) => {
      const id = el.getAttribute("data-h2f-id");
      const tag = el.localName.toLowerCase();
      const r = raw[id] || { cands: [], pseudo: {} };
      const { style, unresolved, vars, envLostIn } = winners(el, r.cands);
      if (unresolved.length) notes.push(id + ": var() with no value in " + unresolved.join(", ") + " (computes as unset)");
      if (envLostIn.length) notes.push(id + ": env() merged into a calc() by Chrome in " + envLostIn.join(", ") + " (Chrome's value written)");
      const attrs = attrsOf(el);
      // (M5, FORMAT v2.4 natural sizes) an img's natural size as Chrome has it, after the srcset density it used (nulls when
      // it drew none); the resolver checks it against the picture's own (an svg with no size keeps nulls and its ratio)
      const natural = tag === "img" ? naturalOf(el) : null;
      if (tag === "icon") for (const a of ICON_ATTRS) if (el.hasAttribute(a)) attrs[a] = el.getAttribute(a);
      const out = { id, tag, name: el.getAttribute("layer-name"), attrs, style };
      if (natural) out.natural = natural;
      if (Object.keys(vars).length) out.vars = vars;
      // (v2.2) the root of a subtree the host expanded from a placeholder: data-h2f-hook="<tag>" and
      // data-h2f-hook-attrs='<the placeholder's attributes as JSON>' (the convention drip's expandChrome shares); neither
      // is an attr
      const hookTag = el.getAttribute("data-h2f-hook");
      if (hookTag) {
        let attrs = {};
        const raw = el.getAttribute("data-h2f-hook-attrs");
        if (raw) { try { attrs = JSON.parse(raw); } catch (e) { notes.push(id + ": data-h2f-hook-attrs is not JSON"); } }
        out.hook = { tag: hookTag, attrs: attrs && typeof attrs === "object" && !Array.isArray(attrs) ? attrs : {} };
      }
      const rawComp = el.getAttribute("data-h2f-component");
      const repeatName = el.getAttribute("data-h2f-repeat") || el.getAttribute("data-h2f-list");
      const itemAttr = (el.getAttribute("data-h2f-item") || "").trim();
      const slotAttr = (el.getAttribute("data-h2f-slot") || "").trim();
      const sourceAttr = (el.getAttribute("data-h2f-source") || "").trim();
      const rawProps = el.getAttribute("data-h2f-props");
      const rawCbs = el.getAttribute("data-h2f-callbacks");
      const owner = el.getAttribute("data-h2f-owner");
      const slotOwner = el.getAttribute("data-h2f-slot-owner");
      const metadata = (key) => {
        const name = "data-h2f-" + key;
        const value = el.getAttribute(name);
        if (!value) return undefined;
        try { return JSON.parse(value); }
        catch { notes.push(id + ": " + name + " is not JSON"); }
      };
      const frames = metadata("frames"), bind = metadata("bind"), cond = metadata("cond"), key = metadata("key");
      if (rawComp || repeatName || itemAttr || slotAttr || sourceAttr || rawProps || rawCbs ||
          owner || slotOwner || frames || bind || cond || key) {
        const comp = {};
        if (rawComp) {
          const parts = rawComp.split(">").map((s) => s.trim()).filter(Boolean);
          if (parts.length) {
            comp.name = parts[0];
            if (parts.length > 1) comp.chain = parts;
          }
        }
        if (rawProps) {
          try {
            const parsed = JSON.parse(rawProps);
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) comp.props = parsed;
          } catch (e) {
            notes.push(id + ": data-h2f-props is not JSON");
          }
        }
        if (rawCbs) {
          const list = rawCbs.split(",").map((s) => s.trim()).filter(Boolean);
          if (list.length) comp.callbacks = list;
        }
        if (repeatName) comp.repeat = repeatName;
        if (itemAttr) comp.itemOf = itemAttr;
        if (slotAttr) comp.slot = slotAttr;
        if (sourceAttr) comp.sourceModule = sourceAttr;
        if (owner) comp.owner = owner;
        if (slotOwner) comp.slotOwner = slotOwner;
        if (Array.isArray(frames)) comp.frames = frames;
        if (bind && typeof bind === "object" && !Array.isArray(bind)) comp.bind = bind;
        if (Array.isArray(cond)) comp.cond = cond;
        if (key && (typeof key.value === "string" || typeof key.value === "number")) {
          comp.itemKey = { ...(typeof key.path === "string" && { path: key.path }), value: key.value };
        }
        if (Object.keys(comp).length) out.component = comp;
      }
      const callbackAttr = el.getAttribute("data-h2f-callback");
      if (callbackAttr && callbackAttr.trim()) out.callback = callbackAttr.trim();
      const events = metadata("events");
      if (Array.isArray(events)) out.events = events.filter(eventBinding);
      else if (events !== undefined) notes.push(id + ": data-h2f-events is not JSON");
      const actions = metadata("set");
      if (actions !== undefined && !el.matches(":disabled")) {
        if (Array.isArray(actions) && actions.every((a) => typeof a?.control === "string" && ["toggle", "check", "uncheck"].includes(a.op))) {
          attrs["data-h2f-set"] = JSON.stringify(actions);
          actors.set(id, actions);
        } else notes.push(id + ": invalid data-h2f-set");
      }
      const cs = getComputedStyle(el);
      if (tag === "svg") {
        out.svg = svgMarkup(el);
        // (v2.2) markup that keeps currentColor takes it from the svg's own color: its text (color among it) and the
        // text of its range, state and scheme entries supply it
        if (/currentColor/.test(out.svg)) out.text = textOf(cs);
      } else {
        const children = [];
        let hasText = false;
        let lines = false; // v1.1: content laid out in lines (inline-level children, rendered text)
        for (const k of fallbackHosts.has(id) ? [] : el.childNodes) {
          if (k.nodeType === 1) {
            if (!k.hasAttribute("data-h2f-id")) continue;
            if (getComputedStyle(k).display.startsWith("inline")) lines = true;
            children.push(node(k));
          } else if (k.nodeType === 3) {
            if (!keepText(k)) continue;
            children.push({ text: k.data });
            lines = true;
            if (k.data.trim() !== "") hasText = true;
          }
        }
        for (const which of ["before", "after"]) {
          const pcs = getComputedStyle(el, "::" + which);
          if (pseudoContent(pcs) && pcs.display.startsWith("inline")) lines = true;
        }
        // a form control (FORMAT v2: text always present; a hidden input is not one: no control, no text)
        const isControl = CONTROL_TAGS.has(tag) && !(tag === "input" && el.type === "hidden");
        if (hasText || (lines && !/^(inline-)?(flex|grid)$/.test(cs.display)) || isControl) out.text = textOf(cs);
        if (allText) out.textAll = textOf(cs);
        const pseudo = {};
        for (const which of ["before", "after"]) {
          const pcs = getComputedStyle(el, "::" + which);
          const content = pseudoContent(pcs, id + "::" + which, drawn);
          if (!content || pcs.display === "none") continue;
          const pw = winners(el, (r.pseudo && r.pseudo[which]) || [], "::" + which);
          const p = { id: id + "::" + which, tag: "::" + which, name: null, attrs: {}, style: pw.style, ...(Object.keys(pw.vars).length ? { vars: pw.vars } : {}), children: content.text ? [{ text: content.text }] : [], states: {}, ranges: [] };
          if (content.text.trim()) p.text = textOf(pcs);
          if (allText) p.textAll = textOf(pcs);
          pseudo[which] = p;
        }
        // (v2) the placeholder of a text input or textarea: its own style and text, no box
        if ((tag === "textarea" || (tag === "input" && TEXTUAL_INPUT.has(el.type))) && (el.getAttribute("placeholder") || "") !== "") {
          const pw = winners(el, (r.pseudo && r.pseudo.placeholder) || [], "::placeholder");
          const pcs = getComputedStyle(el, "::placeholder");
          const p = { id: id + "::placeholder", tag: "::placeholder", name: null, attrs: {}, style: pw.style, ...(Object.keys(pw.vars).length ? { vars: pw.vars } : {}), text: textOf(pcs), children: [{ text: el.getAttribute("placeholder") }], states: {}, ranges: [] };
          if (allText) p.textAll = p.text;
          pseudo.placeholder = p;
        }
        // (v2.5) the ::marker Chrome draws
        const marker = markerOf(el, id, cs, r.pseudo && r.pseudo.marker, drawn);
        if (marker) pseudo.marker = marker;
        // (v2.5) an element in the top layer at rest (a modal dialog, a shown popover): its ::backdrop, whose box is the viewport
        if (el.matches(":modal, :popover-open")) {
          const pw = winners(el, (r.pseudo && r.pseudo.backdrop) || [], "::backdrop");
          pseudo.backdrop = { id: id + "::backdrop", tag: "::backdrop", name: null, attrs: {}, style: pw.style, ...(Object.keys(pw.vars).length ? { vars: pw.vars } : {}), children: [], states: {}, ranges: [] };
        }
        if (Object.keys(pseudo).length) out.pseudo = pseudo;
        if (isControl) out.control = controlOf(el, tag);
        const state = metadata("state");
        if (state !== undefined) {
          if (out.control && Number.isInteger(state?.state) && typeof state.name === "string" && typeof state.owner === "string") {
            const { name, owner, initial, value } = state;
            const checked = el.hasAttribute("checked");
            const key = id + (checked ? ":not(:checked)" : ":checked");
            if (!states.has(state.state)) states.set(state.state, { name, owner, initial, values: [] });
            states.get(state.state).values.push({ value, key });
            controls.set(el.id, { key, checked });
            // resolve.ts serializes only the root of this build. Keep the
            // declaration there as well, alongside the ordered actor program.
            attrs.id = el.id;
            out.control.componentState = state;
          } else notes.push(id + ": invalid data-h2f-state");
        }
        // (v2.5) media: what Chrome draws there becomes a picture (the resolver maps each to picture:<id>); __shot asks for a
        // shot of the box where no file holds it (a video with no poster, a tainted canvas, an iframe, an embed or object
        // that is not an image). audio's src stays out: the emitter draws a player bar, not the sound.
        if (tag === "video" && !el.getAttribute("poster")) out.__shot = "poster";
        if (tag === "audio") delete attrs.src;
        if (tag === "canvas") { try { attrs.src = el.toDataURL("image/png"); } catch (e) { out.__shot = "src"; } }
        if (tag === "iframe") out.__shot = "src";
        if (tag === "embed" || (tag === "object" && fallbackHosts.has(id))) {
          const u = el.getAttribute(tag === "embed" ? "src" : "data");
          const t = (el.getAttribute("type") || "").toLowerCase();
          if (u && (/^image\//.test(t) || /\.(svg|png|jpe?g|gif|webp|avif)([?#]|$)/i.test(u))) attrs.src = u;
          else out.__shot = "src";
        }
        // (v2.5) a canvas keeps its fallback's plain text, to label the bitmap
        if (tag === "canvas") {
          const ft = el.textContent.replace(/\s+/g, " ").trim();
          if (ft) out.fallbackText = ft;
        }
        // (v2) @starting-style: the differences of the style an element starts from on its first render
        if (starting.length) {
          const sc = [];
          let k = 0;
          for (const s of starting) {
            let hit = false;
            try { hit = el.matches(s.sel); } catch (e) { hit = false; }
            if (!hit) continue;
            for (const d of declsOfText(s.text)) sc.push({ ...d, origin: "author", order: 9e8 + k++ });
          }
          if (sc.length) {
            const sw = winners(el, [...r.cands, ...sc]).style;
            const d = {};
            for (const [lh, v] of Object.entries(sw)) if (style[lh] !== v) d[lh] = v;
            if (Object.keys(d).length) out.starting = { style: d };
          }
        }
        out.children = children;
      }
      out.states = {};
      out.ranges = [];
      return out;
    };
    const root = node(rootEl());
    if (!states.size) return { root, notes };
    const openers = {}, closers = {};
    for (const [actor, actions] of actors) {
      const opens = new Set(), closes = new Set();
      for (const { control, op } of actions) {
        const target = controls.get(control);
        if (!target) continue;
        if (op !== (target.checked ? "check" : "uncheck")) opens.add(target.key);
        if (op !== (target.checked ? "uncheck" : "check")) closes.add(target.key);
      }
      for (const key of opens) (openers[key] ??= []).push(actor);
      for (const key of closes) (closers[key] ??= []).push(actor);
    }
    return { root, notes, componentStates: [...states.values()], openers, closers };
  }

  // ------------------------------------------------------------------------------------------ page facts
  function frame(rootStyle) {
    // (M5) the design viewport: 390 x 844 unless the resolver runs with --viewport
    const v = window.__h2fViewport || { width: 390, height: 844 };
    return rootStyle.width === v.width + "px" && rootStyle.height === v.height + "px";
  }

  // (M5, FORMAT v2.3 sourceBytes) the author stylesheets the page applied: a <style>'s text (its rules' text when it has
  // none: a sheet built with insertRule), a linked or imported sheet's address (the resolver counts the bytes it served
  // there, before its own rewriting), a constructed sheet's rules. The resolver's own sheets (data-h2f-own) left out.
  function authorSheets() {
    const out = [];
    const seen = new Set();
    const rulesText = (sheet) => { try { return [...sheet.cssRules].map((r) => r.cssText).join("\n"); } catch (e) { return ""; } };
    const visit = (sheet) => {
      if (!sheet || seen.has(sheet) || sheet.disabled || sheet.__h2fOwn) return;
      seen.add(sheet);
      const own = sheet.ownerNode;
      if (own && own.nodeType === 1 && own.hasAttribute("data-h2f-own")) return;
      if (sheet.href) out.push({ kind: "link", href: sheet.href, rules: rulesText(sheet) });
      else if (own && own.localName === "style" && /\S/.test(own.textContent)) out.push({ kind: "style", text: own.textContent });
      else out.push({ kind: "cssom", text: rulesText(sheet) });
      let rules = null;
      try { rules = sheet.cssRules; } catch (e) { /* cross-origin */ }
      if (rules) for (const r of rules) if (r.styleSheet) visit(r.styleSheet);
    };
    for (const s of document.styleSheets) visit(s);
    for (const s of document.adoptedStyleSheets || []) visit(s);
    return out;
  }

  function naturalOf(img) {
    const w = img.naturalWidth, h = img.naturalHeight;
    if (!img.complete || (!w && !h)) return { width: null, height: null, ratio: null };
    return { width: w || null, height: h || null, ratio: w && h ? Number(fmt(w / h)) : null };
  }
  // each picture's natural size at density 1: loaded alone from the resolver's address for it (decode() works on a frozen
  // page too). {id: {width, height} | null}
  async function pictureSizes(list) {
    const out = {};
    await Promise.all(list.map(({ id, url }) => {
      const i = new Image();
      i.src = url;
      return Promise.race([i.decode().then(() => ({ width: i.naturalWidth, height: i.naturalHeight }), () => null), new Promise((ok) => setTimeout(() => ok(null), 10000))])
        .then((s) => { out[id] = s; });
    }));
    return out;
  }

  function fontsUsed() {
    const out = [];
    for (const f of document.fonts) {
      if (f.status !== "loaded") continue;
      out.push({ family: f.family.replace(/^["']|["']$/g, ""), weight: f.weight, style: f.style, stretch: f.stretch });
    }
    return out;
  }

  async function settle() {
    void document.body.offsetHeight;
    await document.fonts.ready;
    const imgs = [...document.images];
    // (M4) a frozen page (--freeze: its scripts stopped) runs no event handler or frame callback, ours included: decode()
    // alone waits for the load there
    // (M5) every wait in settle has an end: a page whose frames stop (a renderer that draws no more) must not hang it
    const capped = (p, ms) => Promise.race([p, new Promise((ok) => setTimeout(ok, ms))]);
    if (!window.__h2fFrozen) await capped(Promise.all(imgs.map((img) => (img.complete ? null : new Promise((ok) => { img.onload = img.onerror = ok; })))), 15000);
    await capped(Promise.all(imgs.map((img) => img.decode().catch(() => null))), 15000);
    const urls = new Set();
    for (const el of document.querySelectorAll("*")) {
      const bg = getComputedStyle(el).backgroundImage;
      if (bg && bg !== "none") for (const m of bg.matchAll(/url\("([^"]+)"\)/g)) urls.add(m[1]);
    }
    await capped(Promise.all([...urls].map((u) => { const i = new Image(); i.src = u; return i.decode().catch(() => null); })), 15000);
    await capped(document.fonts.ready, 15000);
    if (!window.__h2fFrozen) await capped(new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(ok))), 2000);
    // (M5) no pixels is not broken: an svg with no size (width="0") loads; broken is one that fails to load again
    const broken = [];
    for (const i of imgs) {
      if (!(i.complete && i.naturalWidth === 0)) continue;
      const src = i.currentSrc || i.getAttribute("src");
      if (!src || window.__h2fFrozen) { broken.push(i); continue; }
      const loads = await new Promise((res) => {
        const p = new Image();
        const t = setTimeout(() => res(false), 3000);
        p.onload = () => { clearTimeout(t); res(true); };
        p.onerror = () => { clearTimeout(t); res(false); };
        p.src = src;
      });
      if (!loads) broken.push(i);
    }
    return { broken: broken.map((i) => unPic(i.getAttribute("src"))) };
  }

  // The root frame rule: a root fixed at the design viewport fills the screen (that width x 844).
  function applyWidth(w, isFrame) {
    const b = board();
    if (b) b.style.width = w + "px";
    if (isFrame) rootEl().style.width = w + "px";
    // (v2.2) a host's board sized to the design (the bench's 390-wide #board) takes the width too, or it clips the frame
    if (isFrame && window.__h2fBoardId && board()) board().style.width = w + "px";
    void document.body.offsetHeight;
    // (M4) a transitioned property a width's media rule changes would be drawn part-way (a Tailwind sidebar,
    // -translate-x-full lg:translate-x-0 with transition-transform, at 1440): finished, as at rest. Returns how many
    let n = 0;
    for (const a of document.getAnimations()) if (a instanceof CSSTransition && a.playState !== "finished") { a.finish(); n++; }
    return n;
  }

  function boxes() {
    const out = {};
    for (const el of document.querySelectorAll("[data-h2f-id]")) {
      if (el.getClientRects().length === 0) continue;
      const r = el.getBoundingClientRect();
      if (r.width === 0 && r.height === 0 && getComputedStyle(el).display === "inline") continue;
      out[el.getAttribute("data-h2f-id")] = [fmt(r.x), fmt(r.y), fmt(r.width), fmt(r.height)].map(Number);
    }
    return out;
  }

  // Every @font-face rule the page holds (its own sheets and the injected ones): family, weight, style, first src url.
  function fontFaceRules() {
    const out = [];
    const walk = (rules) => {
      for (const r of rules) {
        if (r instanceof CSSFontFaceRule) {
          const st = r.style;
          const src = st.getPropertyValue("src");
          // (M4) every address in src: Chrome loads the first format it takes (Remix Icon lists an .eot first)
          const base = r.parentStyleSheet && r.parentStyleSheet.href ? r.parentStyleSheet.href : location.href;
          const urls = [...src.matchAll(/url\(\s*["']?([^"')]+)["']?\s*\)/g)].map((m) => new URL(m[1], base).href);
          out.push({
            family: st.getPropertyValue("font-family").replace(/^["']|["']$/g, ""),
            weight: st.getPropertyValue("font-weight") || "normal",
            style: st.getPropertyValue("font-style") || "normal",
            stretch: st.getPropertyValue("font-stretch") || "normal",
            url: urls[0] ?? null,
            urls,
          });
        } else if (r instanceof CSSImportRule) {
          // (M5) a sheet's @import (WPT's @import "/fonts/ahem.css")
          try { if (r.styleSheet) walk(r.styleSheet.cssRules); } catch (e) { /* cross-origin */ }
        } else if (r.cssRules) walk(r.cssRules);
      }
    };
    for (const s of document.styleSheets) {
      try { walk(s.cssRules); } catch (e) { /* cross-origin */ }
    }
    return out;
  }

  // em/rem in a media query count 16px whatever the page sets on html (media queries use the initial font-size)
  // Width conditions of every @media rule (and @import media), as integer boundaries: the predicate changes between
  // b-1 and b. @container queries are counted only.
  function breakpoints() {
    const bounds = new Set();
    const media = new Set();
    const features = {};
    let container = 0;
    const px = (num, unit) => parseFloat(num) * (/r?em/i.test(unit || "") ? 16 : 1);
    const read = (text) => {
      media.add(text);
      const t = text.toLowerCase();
      // non-width features: counted, not resolved (FORMAT v1.3: the lead designs prefers-color-scheme from these)
      for (const m of t.matchAll(/\(\s*([a-z-]+)\s*(?::\s*([a-z0-9-]+))?/g)) {
        const f = m[1];
        if (/^(min-|max-)?width$/.test(f)) continue;
        const key = m[2] ? f + ": " + m[2] : f;
        features[key] = (features[key] || 0) + 1;
      }
      let m;
      const reMin = /min-width\s*:\s*([\d.]+)(px|em|rem)?/g;
      while ((m = reMin.exec(t))) bounds.add(Math.ceil(px(m[1], m[2])));
      const reMax = /max-width\s*:\s*([\d.]+)(px|em|rem)?/g;
      while ((m = reMax.exec(t))) bounds.add(Math.floor(px(m[1], m[2])) + 1);
      // range syntax: width op X, X op width
      const reR1 = /\bwidth\s*(>=|<=|>|<|=)\s*([\d.]+)(px|em|rem)?/g;
      while ((m = reR1.exec(t))) {
        const v = px(m[2], m[3]);
        bounds.add(m[1] === ">=" || m[1] === "<" ? Math.ceil(v) : Math.floor(v) + 1);
        if (m[1] === "=") bounds.add(Math.ceil(v));
      }
      const reR2 = /([\d.]+)(px|em|rem)?\s*(>=|<=|>|<)\s*width\b/g;
      while ((m = reR2.exec(t))) {
        const v = px(m[1], m[2]);
        bounds.add(m[3] === "<=" || m[3] === ">" ? Math.ceil(v) : Math.floor(v) + 1);
      }
    };
    const walk = (rules) => {
      for (const r of rules) {
        if (r instanceof CSSMediaRule) read(r.media.mediaText);
        else if (r instanceof CSSImportRule && r.media && r.media.mediaText) read(r.media.mediaText);
        if (typeof CSSContainerRule !== "undefined" && r instanceof CSSContainerRule) container++;
        if (r instanceof CSSImportRule && r.styleSheet) { try { walk(r.styleSheet.cssRules); } catch (e) {} }
        else if (r.cssRules) walk(r.cssRules);
      }
    };
    // (v2.5) a <picture>'s <source media> conditions are width conditions too: their bounds join the ranges'
    for (const s of document.querySelectorAll("picture > source[media]")) read(s.getAttribute("media"));
    for (const s of document.styleSheets) {
      if (s.media && s.media.mediaText) read(s.media.mediaText);
      try { walk(s.cssRules); } catch (e) {}
    }
    return { bounds: [...bounds].filter((b) => b > 0).sort((a, b) => a - b), media: [...media], container, features };
  }

  // The cascade check: each winning longhand against Chrome's computed value. Equal as written, or else pinned
  // (the value set !important inline on the element itself, in its own context) to see that it computes to the same.
  function cascadeCheck(styles) {
    const out = { equal: 0, resolves: {}, mismatch: [] };
    for (const [id, style] of Object.entries(styles)) {
      const el = byId(id);
      if (!el) continue;
      const before = getComputedStyle(el);
      const keep = el.getAttribute("style");
      for (const [lh, v] of Object.entries(style)) {
        const c = before.getPropertyValue(lh);
        if (c === v) { out.equal++; continue; }
        const sv = v.split("picture:").join(PIC_PREFIX);
        el.style.setProperty(lh, sv, "important");
        const accepted = el.style.getPropertyValue(lh) !== "";
        const after = getComputedStyle(el).getPropertyValue(lh);
        if (keep === null) el.removeAttribute("style"); else el.setAttribute("style", keep);
        if (!accepted) out.mismatch.push({ id, prop: lh, winner: v, computed: c, rejected: true });
        else if (after === c) {
          const why = /%/.test(v) ? "percent" : /\bauto\b/.test(v) ? "auto" : /\b(calc|min|max|clamp)\(/.test(v) ? "calc" : /\d(vw|vh|vmin|vmax|svh|lvh|dvh|svw|lvw|dvw)\b/.test(v) ? "viewport" : /^(normal|none)$/.test(v) ? "keyword" : "serialisation";
          out.resolves[why] = (out.resolves[why] || 0) + 1;
        } else out.mismatch.push({ id, prop: lh, winner: v, computed: c, pinned: after });
      }
    }
    return out;
  }

  // Every computed longhand of every element (custom properties left out), for the rebuild comparison.
  function computedSnapshot() {
    const out = {};
    for (const el of document.querySelectorAll("[data-h2f-id]")) {
      const cs = getComputedStyle(el);
      const o = {};
      for (let i = 0; i < cs.length; i++) { const p = cs[i]; if (!p.startsWith("--") && p !== "text-decoration") o[p] = cs.getPropertyValue(p); }
      out[el.getAttribute("data-h2f-id")] = o;
    }
    return out;
  }

  function tokens(cands) {
    const cs = getComputedStyle(document.documentElement);
    const t = {};
    for (const c of cands) if (c.name.startsWith("--")) { const v = cs.getPropertyValue(c.name).trim(); t[c.name] = envCustom(c.name, v) ?? v; }
    return t;
  }

  window.__h2f = { svgReach, stamp, build, drawnPseudos, shotPrep, shotDone, partStyle, frame, fontsUsed, pictureSizes, authorSheets, settle, applyWidth, boxes, tokens, byId, fontFaceRules, breakpoints, scanWs, cascadeCheck, computedSnapshot,
    // internals the states pass (states.js) reuses
    winners, textOf, pseudoContent, attrsOf, markerDrawn, resolveVars, expand, physical, absolutize, rootEl, svgOf, envOut, envBack };
})();
