// Evaluated in the page after inpage.js (plain JS). FORMAT v2 states: which elements hold which states, what forcing a
// state changes, keyframes, motion control. The cascade itself comes from CDP. Defines window.__h2s.
// The selector scanner (scan, analysePart and helpers) is ported from the 3.0 probe (lead/w2f3/probe/p2.js), with
// the toggled states (checked, disabled/enabled, placeholder-shown) added.
(() => {
  if (window.__h2s) return;
  const H = window.__h2f;
  // (v2.5) open, modal and popover-open: a details or dialog shown open, a dialog shown modal, a popover shown
  // (v2.5) and indeterminate (a checkbox's property), user-invalid (a control the user has worked, its value invalid)
  const ORDER = ["hover", "focus", "focus-visible", "focus-within", "active", "checked", "disabled", "placeholder-shown", "open", "modal", "popover-open", "indeterminate", "user-invalid"];
  const STATE_AT = /^:(hover|focus-visible|focus-within|focus|active|checked|disabled|enabled|placeholder-shown|popover-open|open|modal|indeterminate|user-invalid)(?![-\w(])/i;
  const OPEN_ATTR = /^\[\s*open\s*\]$/i;
  // (v2.5) the control parts FORMAT names
  const UA_PART = /^::(file-selector-button|-webkit-file-upload-button|-webkit-slider-runnable-track|-webkit-slider-thumb|-webkit-progress-bar|-webkit-progress-value|-webkit-meter-bar|-webkit-meter-optimum-value|-webkit-meter-suboptimum-value|-webkit-meter-even-less-good-value|-webkit-color-swatch|-webkit-calendar-picker-indicator|-webkit-search-cancel-button)$/i;
  const idOf = (e) => (e && e.getAttribute ? e.getAttribute("data-h2f-id") : null);
  const stamped = (e) => !!idOf(e);
  const byId = H.byId;

  const MERGE_FN = new Set(['is', 'where', 'not', 'matches', '-webkit-any', 'any']);
  const isHex = (c) => /[0-9a-f]/i.test(c);

  // Skips an escape at s[i] ('\\'); returns the index after it.
  const skipEscape = (s, i) => {
    if (isHex(s[i + 1] || '')) {
      let j = i + 1;
      while (j < s.length && j < i + 7 && isHex(s[j])) j++;
      if (/\s/.test(s[j] || '')) j++;
      return j;
    }
    return i + 2;
  };
  const skipString = (s, i) => {
    const q = s[i];
    let j = i + 1;
    while (j < s.length && s[j] !== q) j += s[j] === '\\' ? 2 : 1;
    return j + 1;
  };
  const skipBracket = (s, i) => {
    let j = i + 1;
    while (j < s.length && s[j] !== ']') {
      if (s[j] === '"' || s[j] === "'") j = skipString(s, j);
      else if (s[j] === '\\') j = skipEscape(s, j);
      else j++;
    }
    return j + 1;
  };

  // Top-level split on commas.
  const splitTop = (s) => {
    const out = [];
    let depth = 0, start = 0, i = 0;
    while (i < s.length) {
      const c = s[i];
      if (c === '\\') { i = skipEscape(s, i); continue; }
      if (c === '"' || c === "'") { i = skipString(s, i); continue; }
      if (c === '[') { i = skipBracket(s, i); continue; }
      if (c === '(') depth++;
      else if (c === ')') depth--;
      else if (c === ',' && depth === 0) { out.push(s.slice(start, i).trim()); start = i + 1; }
      i++;
    }
    out.push(s.slice(start).trim());
    return out.filter(Boolean);
  };

  // The end of the compound that runs through position i (same depth).
  const compoundEnd = (s, i) => {
    let depth = 0;
    while (i < s.length) {
      const c = s[i];
      if (c === '\\') { i = skipEscape(s, i); continue; }
      if (c === '"' || c === "'") { i = skipString(s, i); continue; }
      if (c === '[') { i = skipBracket(s, i); continue; }
      if (c === '(') depth++;
      else if (c === ')') { if (depth === 0) return i; depth--; }
      else if (depth === 0 && /[\s>+~,]/.test(c)) return i;
      i++;
    }
    return i;
  };

  // A trailing pseudo-element of a complex selector, at depth 0:
  // { base, pseudo, after } where after is text that follows it.
  const pseudoElement = (s) => {
    let depth = 0, i = 0;
    while (i < s.length) {
      const c = s[i];
      if (c === '\\') { i = skipEscape(s, i); continue; }
      if (c === '"' || c === "'") { i = skipString(s, i); continue; }
      if (c === '[') { i = skipBracket(s, i); continue; }
      if (c === '(') depth++;
      else if (c === ')') depth--;
      else if (depth === 0 && c === ':' && s[i + 1] === ':') {
        let j = i + 2;
        while (j < s.length && /[-\w]/.test(s[j])) j++;
        if (s[j] === '(') {
          let d = 0;
          for (; j < s.length; j++) { if (s[j] === '(') d++; else if (s[j] === ')') { d--; if (d === 0) { j++; break; } } }
        }
        return { base: s.slice(0, i), pseudo: s.slice(i, j), after: s.slice(j) };
      }
      i++;
    }
    return { base: s, pseudo: null, after: '' };
  };

  // Scans one complex selector (no pseudo-element) for state pseudo-classes.
  const scan = (s) => {
    const occ = [];
    const root = { fn: '', cstart: 0, open: -1, close: s.length, args: [{ comb: false }], parent: null };
    const frames = [root];
    let i = 0;
    while (i < s.length) {
      const c = s[i];
      const top = frames[frames.length - 1];
      if (c === '\\') { i = skipEscape(s, i); continue; }
      if (c === '"' || c === "'") { i = skipString(s, i); continue; }
      if (c === '[') {
        // (v2.5) [open] is the open state of a details or dialog
        const j = skipBracket(s, i);
        if (OPEN_ATTR.test(s.slice(i, j))) occ.push({ state: 'open', start: i, end: j, frame: top, arg: top.args[top.args.length - 1], cstart: top.cstart, depth: frames.length - 1, stack: frames.map((f) => f.fn) });
        i = j;
        continue;
      }
      if (c === '(') {
        let k = i - 1;
        while (k >= 0 && /[-\w]/.test(s[k])) k--;
        const fn = s[k] === ':' ? s.slice(k + 1, i).toLowerCase() : '';
        const f = { fn, open: i, cstart: i + 1, args: [{ comb: false }], parent: top,
          parg: top.args[top.args.length - 1], pcstart: top.cstart };
        frames.push(f);
        i++;
        while (i < s.length && /\s/.test(s[i])) i++;
        f.cstart = i;
        continue;
      }
      if (c === ')') {
        if (frames.length > 1) { const f = frames.pop(); f.close = i; }
        i++;
        continue;
      }
      if (c === ',') {
        top.args.push({ comb: false });
        i++;
        while (i < s.length && /\s/.test(s[i])) i++;
        top.cstart = i;
        continue;
      }
      if (/[\s>+~]/.test(c)) {
        let j = i, real = false;
        while (j < s.length && /[\s>+~]/.test(s[j])) { if (s[j] !== ' ' && !/\s/.test(s[j])) real = true; j++; }
        const atStart = i <= top.cstart;
        const atEnd = j >= s.length || s[j] === ',' || s[j] === ')';
        if (!atEnd && (!atStart || real)) top.args[top.args.length - 1].comb = true;
        if (!atEnd) top.cstart = j;
        i = j;
        continue;
      }
      if (c === ':') {
        if (s[i + 1] === ':') { i += 2; continue; }
        const m = STATE_AT.exec(s.slice(i));
        if (m) {
          occ.push({ state: m[1].toLowerCase(), start: i, end: i + m[0].length, frame: top,
            arg: top.args[top.args.length - 1], cstart: top.cstart, depth: frames.length - 1,
            stack: frames.map((f) => f.fn) });
          i += m[0].length;
          continue;
        }
      }
      i++;
    }
    return occ;
  };

  // Replaces each state occurrence inside [from, to) of s, by what fn says.
  const replaceOcc = (s, occ, from, to, fn) => {
    let out = s.slice(from, to);
    const inside = occ.filter((o) => o.start >= from && o.end <= to).sort((a, b) => b.start - a.start);
    for (const o of inside) out = out.slice(0, o.start - from) + fn(o) + out.slice(o.end - from);
    return out;
  };

  // A complex selector part, analysed: the host compound of each state, the
  // marker selector that emulates states with attributes, and the relaxed
  // selector that matches every element the part could style.
  const analysePart = (part) => {
    const pe = pseudoElement(part);
    // (v2.2) a state on a UA pseudo-element (::-webkit-calendar-picker-indicator:hover) is left out: controls become
    // Flutter controls
    // (v2.5) a state on a control's part (::file-selector-button:hover, ::-webkit-slider-thumb:active) is the control's:
    // the resolver forces it on the control and its parts
    if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, '')) && UA_PART.test(pe.pseudo || '')) {
      const a = analysePart(pe.base + pe.after);
      if (a && !a.ua && !a.unsupported) { a.part = part; a.pseudo = pe.pseudo; }
      return a;
    }
    if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, '')) && /::-(webkit|moz|ms)-/i.test(part)) return { part, ua: true };
    if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, ''))) return { part, unsupported: 'state on a pseudo-element' };
    if (pe.after.trim()) return { part, unsupported: 'text after a pseudo-element' };
    const base = pe.base.trim();
    const occ = scan(base);
    if (!occ.length) return null;
    const neg = (o) => o.stack.includes('not');
    const hosts = occ.map((o) => {
      let st = o.cstart, en = compoundEnd(base, o.end), frame = o.frame, arg = o.arg;
      while (frame.parent && MERGE_FN.has(frame.fn) && !arg.comb) {
        st = frame.pcstart;
        en = compoundEnd(base, frame.close + 1);
        arg = frame.parg;
        frame = frame.parent;
      }
      const text = replaceOcc(base, occ, st, en, (x) => (neg(x) ? '[data-h2never]' : ':is(*)')) || '*';
      const self = !frame.parent && en >= base.length;
      return { state: o.state, host: text, self, negated: neg(o), inHas: o.stack.includes('has') };
    });
    const relaxed = replaceOcc(base, occ, 0, base.length, (o) => (neg(o) ? '[data-h2never]' : ':is(*)')) || '*';
    return { part, base, pseudo: pe.pseudo, relaxed, occ: hosts };
  };

  // Resolves a nested rule's selector against its parent's.
  const resolveNested = (sel, parent) => {
    if (!parent) return sel;
    const p = `:is(${parent})`;
    return splitTop(sel).map((x) => {
      if (x.includes('&')) return x.replace(/(?<!\\)&/g, p);
      return /^[>+~]/.test(x) ? `${p} ${x}` : `${p} ${x}`;
    }).join(', ');
  };

  // ------------------------------------------------------------ shadow trees
  // The document and every open shadow root under it (declarative shadow DOM

  // ------------------------------------------------------------------------------------------------ rules
  const FOCUSABLE = 'a[href], area[href], button, input:not([type=hidden]), select, textarea, summary, [tabindex], [contenteditable=""], [contenteditable=true], iframe, audio[controls], video[controls]';
  const focusable = (e) => {
    if (!e.matches(FOCUSABLE)) return false;
    if (e.disabled) return false;
    if (e.getAttribute("tabindex") === "-1" && !e.matches("a[href], button, input, select, textarea")) return false;
    const cs = getComputedStyle(e);
    return cs.display !== "none" && cs.visibility !== "hidden";
  };
  const qsa = (sel) => { try { return [...document.querySelectorAll(sel)]; } catch (e) { return null; } };
  const CHECKABLE = (e) => e.localName === "input" && (e.type === "checkbox" || e.type === "radio");
  const DISABLEABLE = (e) => /^(button|input|select|textarea|fieldset|optgroup|option)$/.test(e.localName);
  const TEXTUAL = new Set(["text", "search", "url", "tel", "email", "password", "number"]);
  const HAS_PLACEHOLDER = (e) => (e.localName === "textarea" || (e.localName === "input" && TEXTUAL.has(e.type))) && (e.getAttribute("placeholder") || "") !== "";
  const CONTROL = (e) => /^(button|input|select|textarea)$/.test(e.localName) && !(e.localName === "input" && e.type === "hidden");
  const CHECKBOX = (e) => e.localName === "input" && e.type === "checkbox";
  // (v2.5) a control whose value is invalid at rest (user-invalid is written only for those)
  const INVALID = (e) => (CONTROL(e) && e.localName !== "button" && e.willValidate && !e.validity.valid);
  // (v2.5) what opens: a details, a dialog (shown modal unless the page shows it open otherwise), a popover
  const POPOVER = (e) => e.hasAttribute("popover") && e.popover != null;
  // (v2.5) a dialog shown at rest: the kind it is shown as. A dialog closed at rest: what its openers leave it (the opener
  // probe's dialogKinds: modal, open or both), modal where no opener is found
  const dialogKind = (d) => (d.matches(":modal") ? ["modal"] : d.open ? ["open"] : (window.__h2s.dialogKinds || {})[idOf(d)] || ["modal"]);
  const openKind = (e, st) => {
    if (st === "open") return e.localName === "details" ? "open" : e.localName === "dialog" ? dialogKind(e) : null;
    if (st === "modal") return e.localName === "dialog" ? dialogKind(e) : null;
    if (st === "popover-open") return POPOVER(e) ? "popover-open" : null;
    return st;
  };

  let parts = [];
  const unsupported = [];
  const widthRules = [];
  function collect() {
    parts = [];
    const walk = (list, ctx) => {
      for (const r of list) {
        const t = r.constructor.name;
        if (t === "CSSStyleRule") {
          const sel = resolveNested(r.selectorText, ctx.parent);
          if (/:(hover|focus|active|checked|disabled|enabled|placeholder-shown|open|modal|popover-open|indeterminate|user-invalid)|\[\s*open\s*\]/i.test(sel)) {
            for (const part of splitTop(sel)) {
              const a = analysePart(part);
              if (!a) continue;
              if (a.ua) continue;
              if (a.unsupported) { unsupported.push(part.slice(0, 160) + ": " + a.unsupported); continue; }
              try { document.querySelector(a.base); } catch (e) { unsupported.push(part.slice(0, 160) + ": selector Chrome cannot query"); continue; }
              a.applies = ctx.applies;
              a.width = ctx.width;
              if (ctx.applies) parts.push(a);
              else if (ctx.width) widthRules.push(part.slice(0, 160));
            }
          }
          if (r.cssRules && r.cssRules.length) walk(r.cssRules, { ...ctx, parent: sel });
        } else if (t === "CSSMediaRule") {
          const width = /width/i.test(r.media.mediaText);
          walk(r.cssRules, { ...ctx, applies: ctx.applies && matchMedia(r.media.mediaText).matches, width: ctx.width || width });
        } else if (t === "CSSSupportsRule") {
          let ok = true;
          try { ok = CSS.supports(r.conditionText); } catch (e) { ok = true; }
          walk(r.cssRules, { ...ctx, applies: ctx.applies && ok });
        } else if (t === "CSSLayerBlockRule" || t === "CSSContainerRule" || t === "CSSStartingStyleRule") {
          if (t !== "CSSStartingStyleRule") walk(r.cssRules, ctx);
        } else if (t === "CSSImportRule") {
          try { if (r.styleSheet) walk(r.styleSheet.cssRules, ctx); } catch (e) { /* cross-origin */ }
        }
      }
    };
    for (const sh of document.styleSheets) {
      let list;
      try { list = sh.cssRules; } catch (e) { continue; }
      const media = sh.media && sh.media.mediaText;
      walk(list, { parent: null, applies: !media || matchMedia(media).matches, width: !!media && /width/i.test(media) });
    }
  }

  // owners: id -> Set(state); partsOf: "id|state" -> Set(part index)
  let owners = new Map();
  let partsOf = new Map();
  let fwParts = [];
  // In a script-free capture only native or declared open actions can change the page.
  let declaredStates;
  function staticOpeners() {
    const openers = {}, closers = {};
    for (const { key, id } of declaredOpeners()) {
      const ids = openers[key] ||= [];
      if (!ids.includes(id)) ids.push(id);
    }
    declaredStates = new Set(Object.keys(openers));
    probeBegin();
    for (const key of declaredStates) {
      const [id] = key.split(":");
      const kind = key.slice(id.length + 1).replace(/^not\(:(.*)\)$/, "$1");
      toggle(id, kind);
      try {
        const ids = declaredClosers(id);
        if (ids.length) closers[key] = ids;
      } finally { untoggle(); undoMutations(); }
    }
    return { openers, closers };
  }
  function plan() {
    collect();
    owners = new Map();
    partsOf = new Map();
    const add = (e, st, pi) => {
      const id = idOf(e);
      if (!id) return;
      if (declaredStates) {
        if (st === "indeterminate") return;
        if (["modal", "open", "popover-open"].includes(st) && e.localName !== "details" &&
            !declaredStates.has(id + ":" + st) && !declaredStates.has(id + ":not(:" + st + ")")) return;
      }
      if (!owners.has(id)) owners.set(id, new Set());
      owners.get(id).add(st);
      if (pi >= 0) {
        const k = id + "|" + st;
        if (!partsOf.has(k)) partsOf.set(k, new Set());
        partsOf.get(k).add(pi);
      }
    };
    fwParts = [];
    parts.forEach((p, pi) => {
      const subj = qsa(p.relaxed) || [];
      if (p.occ.some((o) => o.state.toLowerCase() === "focus-within")) fwParts.push(pi);
      for (const o of p.occ) {
        const st = o.state.toLowerCase() === "enabled" ? "disabled" : o.state.toLowerCase();
        let hosts;
        const generic = !/[.#\[]|^[a-z]/i.test(o.host.replace(/:is\(\*\)|\[data-h2never\]/g, ""));
        if (generic) {
          const set = new Set();
          for (const e of subj) for (let a = e; a && a !== document.documentElement; a = a.parentElement) set.add(a);
          hosts = [...set];
        } else hosts = qsa(o.host) || [];
        for (const h of hosts) {
          if (!stamped(h)) continue;
          if ((st === "focus" || st === "focus-visible") && !focusable(h)) continue;
          if (st === "focus-within" && !(focusable(h) || [...h.querySelectorAll(FOCUSABLE)].some(focusable))) continue;
          if (st === "checked" && !CHECKABLE(h)) continue;
          if (st === "disabled" && !DISABLEABLE(h)) continue;
          if (st === "placeholder-shown" && !HAS_PLACEHOLDER(h)) continue;
          if (st === "indeterminate" && !CHECKBOX(h)) continue;
          if (st === "user-invalid" && !INVALID(h)) continue;
          const k = openKind(h, st);
          if (!k) continue;
          for (const kk of [].concat(k)) add(h, kk, pi);
        }
      }
    });
    // the browser's own state styles: the focus ring on everything focusable, the active link colour, disabled controls
    for (const e of document.querySelectorAll("[data-h2f-id]")) {
      if (focusable(e)) add(e, "focus-visible", -1);
      if (e.matches("a[href]")) add(e, "active", -1);
      if (CONTROL(e)) add(e, "disabled", -1);
      // (v2.5) the browser shows a details' content, a dialog and a popover only while open
      if (e.localName === "details") add(e, "open", -1);
      if (e.localName === "dialog") for (const k of dialogKind(e)) add(e, k, -1);
      if (POPOVER(e)) add(e, "popover-open", -1);
      // (v2.5) a checkbox shown indeterminate (set in script): its other look
      if (CHECKBOX(e) && e.indeterminate) add(e, "indeterminate", -1);
    }
    const out = [];
    for (const [id, set] of owners) {
      const e = byId(id);
      const states = ORDER.filter((s) => set.has(s));
      const base = {
        checked: CHECKABLE(e) ? e.checked : null,
        disabled: DISABLEABLE(e) ? e.matches(":disabled") : null,
        placeholderShown: HAS_PLACEHOLDER(e) ? e.matches(":placeholder-shown") : null,
        open: e.localName === "details" || e.localName === "dialog" ? e.open : null,
        modal: e.localName === "dialog" ? e.matches(":modal") : null,
        popoverOpen: POPOVER(e) ? e.matches(":popover-open") : null,
        indeterminate: CHECKBOX(e) ? e.indeterminate : null,
      };
      out.push({ id, states, base });
    }
    const darkRule = (() => {
      let found = false;
      const walk = (list) => { for (const r of list) { if (r.constructor.name === "CSSMediaRule" && /prefers-color-scheme\s*:\s*dark/i.test(r.media.mediaText)) found = true; if (r.cssRules) walk(r.cssRules); } };
      for (const sh of document.styleSheets) { try { walk(sh.cssRules); } catch (e) { /* cross-origin */ } }
      return found;
    })();
    let darkScheme = false;
    for (const e of [document.documentElement, ...document.querySelectorAll("[data-h2f-id]")]) if (/dark/.test(getComputedStyle(e).colorScheme)) { darkScheme = true; break; }
    return { owners: out, parts: parts.length, unsupported: [...new Set(unsupported)], widthRules: widthRules.length, dark: darkRule || darkScheme, darkRule, darkScheme };
  }

  // the parts whose match can change when these owners take these states
  function partsFor(list) {
    const set = new Set();
    let focus = false;
    for (const { id, states } of list) {
      for (const s of states) {
        const st = s.replace(/^not\(:(.*)\)$/, "$1");
        for (const pi of partsOf.get(id + "|" + st) || []) set.add(pi);
        if (st === "focus" || st === "focus-visible") focus = true;
      }
    }
    // forced focus makes the owner and its ancestors :focus-within
    if (focus) for (const pi of fwParts) set.add(pi);
    return [...set];
  }
  let snap0 = new Map();
  // Map inner SVG descendants (e.g. `.rings-card:has(.ring-move:hover) .rings .g-move`) up to their
  // enclosing stamped `<svg data-h2f-id="...">` so per-state `svgOf` re-serializes the SVG.
  const stampedOrSvg = (e) => (stamped(e) ? e : (e && e.closest ? e.closest("svg[data-h2f-id]") : null));
  const matchSet = (p) => new Set((qsa(p.base) || []).filter((e) => !!stampedOrSvg(e)));
  function snapParts(pis) { snap0 = new Map(pis.map((pi) => [pi, matchSet(parts[pi])])); return pis.length; }
  function deltaParts(pis) {
    const out = new Map();
    for (const pi of pis) {
      const p = parts[pi];
      const a0 = snap0.get(pi) || new Set();
      const a1 = matchSet(p);
      const ps = p.pseudo ? p.pseudo.replace(/^::?/, "").toLowerCase() : "";
      const note = (e) => {
        const host = stampedOrSvg(e);
        if (!host) return;
        const id = idOf(host);
        if (!out.has(id)) out.set(id, new Set());
        out.get(id).add(ps);
      };
      for (const e of a1) if (!a0.has(e)) note(e);
      for (const e of a0) if (!a1.has(e)) note(e);
    }
    return [...out].map(([id, s]) => [id, [...s]]);
  }

  // ------------------------------------------------------------------------------------------------ toggles
  const saved = [];
  function toggle(id, kind) {
    const e = byId(id);
    if (kind === "checked") {
      for (const x of document.querySelectorAll("input")) if (CHECKABLE(x)) saved.push(() => { x.checked = x.__h2sChecked; }) && (x.__h2sChecked = x.checked);
      e.checked = !e.checked;
    } else if (kind === "disabled") {
      const was = e.disabled;
      saved.push(() => { e.disabled = was; });
      e.disabled = !was;
    } else if (kind === "placeholder-shown") {
      const was = e.value;
      saved.push(() => { e.value = was; });
      e.value = was === "" ? e.getAttribute("placeholder") : "";
    } else if (kind === "indeterminate") {
      const was = e.indeterminate;
      saved.push(() => { e.indeterminate = was; });
      e.indeterminate = !was;
    } else if (kind === "open" || kind === "modal" || kind === "popover-open") {
      // (v2.5) the real property or method; everything that opens is put back as it was (an exclusive details group, an
      // auto popover closing another, a page handler)
      const snap = openState();
      if (!mutationLog) watchMutations();
      saved.push(() => restoreOpen(snap));
      try {
        if (e.localName === "details") e.open = !e.open;
        else if (e.localName === "dialog") {
          if (e.open) e.close();
          else if (kind === "modal") e.showModal();
          else e.show();
        } else if (e.matches(":popover-open")) e.hidePopover();
        else e.showPopover();
      } catch (err) { toggleErrors.push(id + ":" + kind + ": " + String((err && err.message) || err)); }
    }
    void document.body.offsetHeight;
  }
  const toggleErrors = [];
  const openState = () => Object.assign([...document.querySelectorAll("details, dialog, [popover]")].map((x) => ({
    x, open: x.localName === "details" || x.localName === "dialog" ? x.open : null,
    modal: x.localName === "dialog" ? x.matches(":modal") : null, pop: POPOVER(x) ? x.matches(":popover-open") : null,
  })), { active: document.activeElement });
  function restoreOpen(snap) {
    const tryDo = (f) => { try { f(); } catch (e) { /* put back as far as it goes */ } };
    for (const s of snap) {
      const x = s.x;
      if (x.localName === "details") { if (x.open !== s.open) x.open = s.open; continue; }
      if (x.localName === "dialog" && x.open && (!s.open || x.matches(":modal") !== s.modal)) tryDo(() => x.close());
      if (s.pop === false && x.matches(":popover-open")) tryDo(() => x.hidePopover());
    }
    for (const s of snap) {
      const x = s.x;
      if (x.localName === "dialog" && s.open && !x.open) tryDo(() => (s.modal ? x.showModal() : x.show()));
      if (s.pop === true && !x.matches(":popover-open")) tryDo(() => x.showPopover());
    }
    // (v2.5) focus as it was: show() and showModal() focus the dialog or its first control
    const a = snap.active;
    if (a && a !== document.body && a.isConnected) { if (document.activeElement !== a) tryDo(() => a.focus({ preventScroll: true })); }
    else if (document.activeElement && document.activeElement !== document.body) tryDo(() => document.activeElement.blur());
  }
  // (v2.5) every change to the page from an open state on (its handlers' too), undone in reverse once it is closed; the
  // open attribute of a details or dialog is restoreOpen's
  let mutationLog = null;
  // the callback runs while the page's scripts do and takes the records it is given: they are kept
  function watchMutations() {
    const log = [];
    const obs = new MutationObserver((recs) => { log.push(...recs); });
    obs.observe(document, { subtree: true, childList: true, attributes: true, attributeOldValue: true, characterData: true, characterDataOldValue: true });
    mutationLog = { obs, log };
  }
  function undoMutations() {
    if (!mutationLog) return 0;
    const recs = [...mutationLog.log, ...mutationLog.obs.takeRecords()];
    mutationLog.obs.disconnect();
    mutationLog = null;
    let n = 0;
    for (let i = recs.length - 1; i >= 0; i--) {
      const r = recs[i], t = r.target;
      try {
        if (r.type === "attributes") {
          const k = r.attributeName;
          if (/^data-h2f/.test(k) || (k === "open" && (t.localName === "details" || t.localName === "dialog"))) continue;
          if ((t.getAttribute(k)) === r.oldValue) continue;
          if (r.oldValue === null) t.removeAttribute(k);
          else t.setAttribute(k, r.oldValue);
          n++;
        } else if (r.type === "characterData") { if (t.data !== r.oldValue) { t.data = r.oldValue; n++; } }
        else {
          for (const a of r.addedNodes) if (a.parentNode === t) { t.removeChild(a); n++; }
          const before = r.nextSibling && r.nextSibling.parentNode === t ? r.nextSibling : null;
          for (const d of r.removedNodes) if (!d.parentNode) { t.insertBefore(d, before); n++; }
        }
      } catch (e) { /* as far as it goes */ }
    }
    void document.body.offsetHeight;
    for (const a of document.getAnimations()) if (a instanceof CSSTransition && a.playState !== "finished") { try { a.finish(); } catch (e) { a.cancel(); } }
    return n;
  }
  // (v2.5) user-invalid: the resolver works the control with trusted input (CDP) between userPrep and userDone, so
  // that Chrome takes it as the user's; its value ends as it began. untoggle forgets the work: the control's reset
  // algorithm (through a form of its own for a moment) clears its user validity, and its values are put back.
  function userPrep(id) {
    const e = byId(id);
    const checks = [...document.querySelectorAll("input")].filter(CHECKABLE).map((x) => [x, x.checked]);
    const value = e.value, selected = e.localName === "select" ? [...e.options].map((o) => o.selected) : null;
    const putBack = () => {
      for (const [x, c] of checks) x.checked = c;
      if (selected) [...e.options].forEach((o, i) => { o.selected = selected[i]; });
      else if (e.type !== "file" && e.type !== "checkbox" && e.type !== "radio" && e.value !== value) e.value = value;
      if (e.type === "file" && value === "") e.value = "";
    };
    saved.push(() => {
      const f = document.createElement("form");
      f.id = "h2f-reset-" + id;
      f.hidden = true;
      document.body.appendChild(f);
      const had = e.getAttribute("form");
      e.setAttribute("form", f.id);
      try { f.reset(); } catch (err) { /* left as it is */ }
      if (had === null) e.removeAttribute("form");
      else e.setAttribute("form", had);
      f.remove();
      putBack();
    });
    userPutBack = putBack;
    e.focus({ preventScroll: true });
    const t = e.localName === "select" ? "select" : e.localName === "textarea" ? "text" : e.type;
    const kind = TEXTUAL.has(t) || t === "text" ? "text" : t === "checkbox" || t === "radio" ? "check" : t === "select" || t === "file" ? t : "arrow";
    let key = null;
    if (kind === "select") {
      const o = [...e.options].find((x, i) => i !== e.selectedIndex && /\S/.test(x.label || x.text));
      key = o ? (o.label || o.text).trim()[0] : null;
    }
    return { kind, key, number: t === "number" };
  }
  let userPutBack = null;
  function userDone(id) {
    const e = byId(id);
    if (userPutBack) userPutBack();
    userPutBack = null;
    e.blur();
    void document.body.offsetHeight;
    return e.matches(":user-invalid");
  }
  // ------------------------------------------------------------------------------------------------ openers (v2.5)
  // run on the opener probe's copy of the page (openers.ts)
  function openSnapAll() {
    const out = {};
    for (const x of document.querySelectorAll("details, dialog, [popover]")) {
      const id = idOf(x);
      if (!id) continue;
      out[id] = { tag: x.localName, open: x.localName === "details" || x.localName === "dialog" ? x.open : null, modal: x.localName === "dialog" ? x.matches(":modal") : null, pop: POPOVER(x) ? x.matches(":popover-open") : null };
    }
    return out;
  }
  function openKeyOf(id, a, b) {
    if (a.tag === "details") return a.open !== b.open ? id + (a.open ? ":not(:open)" : ":open") : null;
    if (a.tag === "dialog") {
      if (!a.open && b.open) return id + (b.modal ? ":modal" : ":open");
      if (a.open && !b.open) return id + (a.modal ? ":not(:modal)" : ":not(:open)");
      return null;
    }
    if (a.pop !== null && a.pop !== b.pop) return id + (a.pop ? ":not(:popover-open)" : ":popover-open");
    return null;
  }
  // the openers attributes declare, each with the state its click gives from rest
  function declaredOpeners() {
    const rest = openSnapAll();
    const out = [];
    const keyFor = (t, want) => {
      const id = t && idOf(t), a = id && rest[id];
      if (!a) return null;
      if (a.tag === "dialog") {
        if (want === "show-modal") return a.open ? null : id + ":modal";
        if (want === "close") return a.open ? id + (a.modal ? ":not(:modal)" : ":not(:open)") : null;
        return null;
      }
      if (a.pop === null) return null;
      if (a.pop) return want === "toggle" || want === "hide" ? id + ":not(:popover-open)" : null;
      return want === "toggle" || want === "show" ? id + ":popover-open" : null;
    };
    for (const e of document.querySelectorAll("[data-h2f-id]")) {
      const id = idOf(e);
      const d = e.parentElement;
      if (e.localName === "summary" && d && d.localName === "details" && d.querySelector(":scope > summary") === e && rest[idOf(d)]) out.push({ id, key: idOf(d) + (d.open ? ":not(:open)" : ":open") });
      if (e.disabled) continue;
      if (e.popoverTargetElement) { const k = keyFor(e.popoverTargetElement, e.popoverTargetAction || "toggle"); if (k) out.push({ id, key: k }); }
      if (e.commandForElement) {
        const c = String(e.command || "").toLowerCase();
        const want = c === "show-modal" ? "show-modal" : c === "close" || c === "request-close" ? "close" : c === "toggle-popover" ? "toggle" : c === "show-popover" ? "show" : c === "hide-popover" ? "hide" : null;
        const k = want && keyFor(e.commandForElement, want);
        if (k) out.push({ id, key: k });
      }
      if ((e.localName === "button" || e.localName === "input") && e.type === "submit" && e.form && e.form.method === "dialog") {
        const k = keyFor(e.form.closest("dialog"), "close");
        if (k) out.push({ id, key: k });
      }
    }
    return out;
  }
  const INLINE_ON = ["onclick", "onmousedown", "onmouseup", "onpointerdown", "onpointerup"];
  const PRESSABLE = 'button, a[href], summary, input[type=button], input[type=submit], input[type=reset], input[type=image], [role=button], [role=link], [role=menuitem], [role=menuitemcheckbox], [role=menuitemradio], [role=tab], [role=switch], [role=option], [role=combobox], [aria-haspopup]:not([aria-haspopup=false]), [aria-expanded], [aria-controls], [tabindex]:not([tabindex^="-"]), [onclick]';
  const TYPED = /^(file|color|date|datetime-local|month|week|time|text|search|email|url|tel|password|number|range|hidden)$/;
  const NEVER = (e) => e.localName === "select" || e.localName === "textarea" || e.localName === "option" || e.isContentEditable ||
    (e.localName === "input" && TYPED.test(e.type) && !(e.getAttribute("role") === "combobox" || e.hasAttribute("aria-haspopup") || e.hasAttribute("aria-expanded")));
  // what the probe clicks: each element with a listener of its own (own: indexes into [window, document, ...stamped]) and,
  // under each element with one (the whole page for window, document, html and body), each pressable-looking element
  // (PRESSABLE, or the top of a cursor: pointer subtree); a declared opener only with a listener of its own
  function openerCandidates(ownIdx, declaredIds, limit) {
    const list = [window, document, ...document.querySelectorAll("[data-h2f-id]")];
    const own = new Set(ownIdx.map((i) => list[i]).filter(Boolean));
    // an inline handler attribute is a listener CDP does not list while the page's scripts are stopped
    for (const e of list.slice(2)) if (INLINE_ON.some((a) => e.hasAttribute(a))) own.add(e);
    const whole = (x) => x === window || x === document || x === document.documentElement || x === document.body;
    const roots = [...new Set([...own].map((x) => (whole(x) ? document.documentElement : x)))];
    const outer = roots.filter((r) => !roots.some((o) => o !== r && o.contains(r)));
    const declared = new Set(declaredIds);
    const pick = new Set();
    let ownN = 0, delegated = 0;
    for (const x of own) if (!whole(x) && x.nodeType === 1) { ownN++; if (!NEVER(x)) pick.add(x); }
    const pointerTop = (e) => getComputedStyle(e).cursor === "pointer" && !(e.parentElement && getComputedStyle(e.parentElement).cursor === "pointer");
    for (const r of outer) for (const e of r.querySelectorAll("[data-h2f-id]")) {
      if (pick.has(e) || NEVER(e)) continue;
      if (e.matches(PRESSABLE) || pointerTop(e)) { pick.add(e); delegated++; }
    }
    const ids = [];
    for (const e of document.querySelectorAll("[data-h2f-id]")) if (pick.has(e) && !(declared.has(idOf(e)) && !own.has(e))) ids.push(idOf(e));
    return { ids: ids.slice(0, limit), total: ids.length, own: ownN, delegated };
  }
  let probe = null;
  function probeBegin() {
    probe = { rest: openSnapAll(), objs: openState(), checks: [...document.querySelectorAll("input")].filter(CHECKABLE).map((x) => [x, x.checked]), url: location.href, scroll: [scrollX, scrollY], scrolls: [] };
  }
  // scrolled into view; its centre if a click there lands on it (null when it has no box or another covers it)
  function probeAim(id) {
    const e = byId(id);
    if (!e) return null;
    probe.scrolls = [];
    for (let a = e.parentElement; a; a = a.parentElement) if (a.scrollTop || a.scrollLeft || a.scrollHeight > a.clientHeight || a.scrollWidth > a.clientWidth) probe.scrolls.push([a, a.scrollLeft, a.scrollTop]);
    e.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
    const r = [...e.getClientRects()].find((q) => q.width >= 1 && q.height >= 1);
    if (!r) return null;
    const x = r.left + r.width / 2, y = r.top + r.height / 2;
    if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) return null;
    const hit = document.elementFromPoint(x, y);
    return hit && (hit === e || e.contains(hit)) ? { x, y, desc: descOf(e) } : null;
  }
  // (census) an element in a few words: tag, role, id, first class, its text
  function descOf(e) {
    const t = (e.textContent || "").replace(/\s+/g, " ").trim().slice(0, 40);
    const c = typeof e.className === "string" && e.className.trim() ? "." + e.className.trim().split(/\s+/)[0] : "";
    return e.localName + (e.id ? "#" + e.id : "") + c + (e.getAttribute("role") ? "[role=" + e.getAttribute("role") + "]" : "") + (t ? ' "' + t + '"' : "");
  }
  function probeWatch() { if (!mutationLog) watchMutations(); }
  function probeRead() {
    const now = openSnapAll(), out = [];
    for (const [id, a] of Object.entries(probe.rest)) { const b = now[id]; const k = b && openKeyOf(id, a, b); if (k) out.push(k); }
    return out;
  }
  function probeClose() { restoreOpen(probe.objs); }
  function probeReset() {
    const undone = undoMutations();
    for (const [x, c] of probe.checks) if (x.checked !== c) x.checked = c;
    for (const [a, l, t] of probe.scrolls.reverse()) { a.scrollLeft = l; a.scrollTop = t; }
    probe.scrolls = [];
    scrollTo(probe.scroll[0], probe.scroll[1]);
    if (document.activeElement && document.activeElement !== document.body) document.activeElement.blur();
    if (location.href !== probe.url) { try { history.replaceState(history.state, "", probe.url); } catch (e) { /* left */ } }
    return { undone, left: probeRead().length };
  }
  const isDialog = (id) => { const e = byId(id); return !!e && e.localName === "dialog"; };

  // (census) what a click changed beyond the open states, net, from the mutation records since probeWatch (kept for the
  // undo): per kind (class, aria, hidden, data, style, attr, text, nodes, url) and the stamped ids it touched
  function probeDiff() {
    if (!mutationLog) return null;
    mutationLog.log.push(...mutationLog.obs.takeRecords());
    const attrOld = new Map(), textOld = new Map(), added = new Set(), removed = new Set();
    for (const r of mutationLog.log) {
      const t = r.target;
      if (r.type === "attributes") {
        const k = r.attributeName;
        if (/^data-h2f/.test(k) || (k === "open" && (t.localName === "details" || t.localName === "dialog"))) continue;
        if (!attrOld.has(t)) attrOld.set(t, new Map());
        if (!attrOld.get(t).has(k)) attrOld.get(t).set(k, r.oldValue);
      } else if (r.type === "characterData") { if (!textOld.has(t)) textOld.set(t, r.oldValue); }
      else {
        for (const a of r.addedNodes) if (!(a.nodeType === 1 && a.hasAttribute("data-h2f-own"))) { if (removed.has(a)) removed.delete(a); else added.add(a); }
        for (const d of r.removedNodes) { if (added.has(d)) added.delete(d); else removed.add(d); }
      }
    }
    const kinds = {}, ids = new Set(), names = new Set();
    const owner = (n) => { for (let x = n; x; x = x.parentNode) if (x.nodeType === 1 && x.hasAttribute && x.hasAttribute("data-h2f-id")) return idOf(x); return null; };
    const note = (kind, n) => { kinds[kind] = (kinds[kind] || 0) + 1; const o = owner(n); if (o) ids.add(o); };
    for (const [t, m] of attrOld) for (const [k, old] of m) {
      if (t.getAttribute(k) === old) continue;
      const kind = k === "class" ? "class" : k.startsWith("aria-") ? "aria" : k === "hidden" ? "hidden" : k.startsWith("data-") ? "data" : k === "style" ? "style" : "attr";
      if (kind === "aria" || kind === "attr" || kind === "data") names.add(k);
      note(kind, t);
    }
    for (const [t, old] of textOld) if (t.data !== old) note("text", t.parentNode);
    const live = [...added].filter((a) => a.isConnected);
    const gone = [...removed].filter((d) => !d.isConnected);
    const textOnly = [...live, ...gone].every((n) => n.nodeType === 3);
    for (const a of live) note(textOnly ? "text" : "nodes", a.parentNode || a);
    for (const d of gone) { kinds[textOnly ? "text" : "nodes"] = (kinds[textOnly ? "text" : "nodes"] || 0) + 1; }
    if (location.href !== probe.url) kinds.url = 1;
    const sorted = [...ids].sort((a, b) => Number(a.slice(1)) - Number(b.slice(1)));
    return Object.keys(kinds).length ? { kinds, ids: sorted.slice(0, 40), touched: ids.size, names: [...names].slice(0, 12), samples: sorted.slice(0, 3).map((i) => descOf(byId(i))) } : null;
  }

  // ------------------------------------------------------------------------------------------------ closers (v2.5)
  // every open state of the page: a details either way, a dialog shown at rest (not(:open) or not(:modal)) or closed (its
  // kinds from the openers, modal where none), a popover either way
  function openStates(kinds) {
    const out = [];
    for (const x of document.querySelectorAll("details, dialog, [popover]")) {
      const id = idOf(x);
      if (!id) continue;
      if (x.localName === "details") out.push({ id, kind: "open", key: id + (x.open ? ":not(:open)" : ":open") });
      else if (x.localName === "dialog") {
        if (x.open) { const m = x.matches(":modal"); out.push({ id, kind: m ? "modal" : "open", key: id + (m ? ":not(:modal)" : ":not(:open)") }); }
        else for (const k of (kinds || {})[id] || ["modal"]) out.push({ id, kind: k, key: id + ":" + k });
      } else if (POPOVER(x)) out.push({ id, kind: "popover-open", key: id + (x.matches(":popover-open") ? ":not(:popover-open)" : ":popover-open") });
    }
    return out;
  }
  // the element back as at rest
  function probeBack(xid) {
    const a = probe.rest[xid], b = openSnapAll()[xid];
    return !!a && !!b && a.open === b.open && a.modal === b.modal && a.pop === b.pop;
  }
  // with the page in a state of xid: the elements whose declared action takes xid back to rest
  function declaredClosers(xid) {
    const X = byId(xid), now = openSnapAll()[xid], rest = probe.rest[xid];
    if (!X || !now || !rest) return [];
    const out = [];
    const want = (w) => {
      if (X.localName === "dialog") {
        if (w === "close") return now.open && !rest.open;
        if (w === "show-modal") return !now.open && rest.open && rest.modal;
        return false;
      }
      if (rest.pop === null) return false;
      if (w === "toggle") return now.pop !== rest.pop;
      if (w === "hide") return now.pop && !rest.pop;
      if (w === "show") return !now.pop && rest.pop;
      return false;
    };
    for (const e of document.querySelectorAll("[data-h2f-id]")) {
      const id = idOf(e);
      if (X.localName === "details" && e.localName === "summary" && e.parentElement === X && X.querySelector(":scope > summary") === e) { out.push(id); continue; }
      if (e.disabled) continue;
      if (e.popoverTargetElement === X && want(e.popoverTargetAction || "toggle")) { out.push(id); continue; }
      if (e.commandForElement === X) {
        const c = String(e.command || "").toLowerCase();
        const w = c === "close" || c === "request-close" ? "close" : c === "show-modal" ? "show-modal" : c === "toggle-popover" ? "toggle" : c === "hide-popover" ? "hide" : c === "show-popover" ? "show" : null;
        if (w && want(w)) { out.push(id); continue; }
      }
      if ((e.localName === "button" || e.localName === "input") && e.type === "submit" && e.form && e.form.method === "dialog" && e.form.closest("dialog") === X && want("close")) out.push(id);
    }
    return out;
  }
  // with the page in a state of xid: the candidates inside its subtree and its openers (declared closers known, not
  // clicked), and up to two points outside it with no candidate under them where it is open and light dismiss does not
  // already close it (an auto or hint popover, a dialog with closedby=any); a point on the element itself is its backdrop
  function closerCandidates(xid, ownIdx, openerIds, limit) {
    const X = byId(xid);
    if (!X) return { ids: [], points: [] };
    const declared = declaredClosers(xid);
    const all = openerCandidates(ownIdx, declared, 100000).ids;
    const openers = new Set(openerIds);
    const ids = all.filter((id) => { const e = byId(id); return e && (X.contains(e) || openers.has(id)); }).slice(0, limit);
    const points = [];
    const now = openSnapAll()[xid];
    const isOpen = now && (now.open === true || now.pop === true);
    const pop = POPOVER(X) ? String(X.popover || "").toLowerCase() : null;
    const dismiss = (pop === "auto" || pop === "hint") || (X.localName === "dialog" && String(X.closedBy || X.getAttribute("closedby") || "").toLowerCase() === "any");
    if (isOpen && !dismiss) {
      const cand = new Set(all.map(byId));
      const r = X.getBoundingClientRect();
      const W = innerWidth, H = innerHeight;
      const spots = [[8, 8], [W - 8, H - 8], [W - 8, 8], [8, H - 8], [W / 2, 8], [W / 2, H - 8], [8, H / 2], [W - 8, H / 2]];
      for (const [x, y] of spots) {
        if (points.length >= 2) break;
        if (x >= r.left - 2 && x <= r.right + 2 && y >= r.top - 2 && y <= r.bottom + 2) continue;
        const hit = document.elementFromPoint(x, y);
        if (!hit) continue;
        if (hit === X) { points.push({ x, y, label: xid + "::backdrop" }); continue; }
        let free = true;
        for (let a = hit; a; a = a.parentElement) if (cand.has(a)) { free = false; break; }
        if (free) points.push({ x, y, label: "outside" });
      }
    }
    return { ids, points };
  }
  // a point still lands as planned (the label it gets now, or null when a candidate is under it)
  function pointLabel(xid, x, y) {
    const X = byId(xid), hit = document.elementFromPoint(x, y);
    if (!X || !hit) return null;
    if (hit === X) return xid + "::backdrop";
    return X.contains(hit) ? null : "outside";
  }

  // (v2.5) the whitelisted attributes of every element, for the attrs an open state changes
  function attrSnap() {
    const out = {};
    for (const e of document.querySelectorAll("[data-h2f-id]")) out[idOf(e)] = H.attrsOf(e);
    return out;
  }
  function untoggle() {
    while (saved.length) saved.pop()();
    void document.body.offsetHeight;
  }

  // ------------------------------------------------------------------------------------------------ cascade
  // Winners, text and pseudo-elements of the given elements as they stand now (a state applied). raw: id -> {cands, pseudo}
  function buildSome(raw) {
    const out = {};
    for (const [id, r] of Object.entries(raw)) {
      const el = byId(id);
      if (!el) continue;
      const cs = getComputedStyle(el);
      const o = { style: H.winners(el, r.cands).style, text: H.textOf(cs), pseudo: {} };
      for (const which of ["before", "after"]) {
        const pcs = getComputedStyle(el, "::" + which);
        const content = H.pseudoContent(pcs);
        if (!content || pcs.display === "none") { o.pseudo[which] = null; continue; }
        o.pseudo[which] = { style: H.winners(el, (r.pseudo && r.pseudo[which]) || [], "::" + which).style, text: H.textOf(pcs), content: content.text };
      }
      if (r.pseudo && r.pseudo.placeholder) o.pseudo.placeholder = { style: H.winners(el, r.pseudo.placeholder, "::placeholder").style, text: H.textOf(getComputedStyle(el, "::placeholder")) };
      // (v2.5) a list item's ::marker
      if (H.markerDrawn(el)) o.pseudo.marker = { style: H.winners(el, (r.pseudo && r.pseudo.marker) || [], "::marker").style, text: H.textOf(getComputedStyle(el, "::marker")) };
      else if (r.pseudo && r.pseudo.marker) o.pseudo.marker = null;
      // (v2.5) a dialog's or popover's ::backdrop, while it is in the top layer
      if (el.localName === "dialog" || POPOVER(el)) o.pseudo.backdrop = el.matches(":modal, :popover-open") ? { style: H.winners(el, (r.pseudo && r.pseudo.backdrop) || [], "::backdrop").style } : null;
      out[id] = o;
    }
    return out;
  }
  // computed text of elements (and "id::before" pseudo-elements) as they stand now
  function textsOf(ids) {
    const out = {};
    for (const id of ids) {
      const m = /^(.*?)(::(before|after|placeholder))?$/.exec(id);
      const el = byId(m[1]);
      if (!el) continue;
      out[id] = H.textOf(getComputedStyle(el, m[2] || null));
    }
    return out;
  }

  // ------------------------------------------------------------------------------------------------ motion
  // The rest state: running CSS animations parked (cancelled, kept for the motion frames), transitions finished.
  const parked = [];
  const keyOf = (a) => { const t = a.effect && a.effect.target; const id = idOf(t); return id ? id + (a.effect.pseudoElement || "") : null; };
  function rest() {
    for (const a of document.getAnimations()) {
      if (typeof CSSAnimation !== "undefined" && a instanceof CSSAnimation) {
        const id = keyOf(a);
        if (id) parked.push({ anim: a, id, name: a.animationName });
        a.cancel();
      } else {
        try { a.finish(); } catch (e) { a.cancel(); }
      }
    }
    void document.body.offsetHeight;
    return parked.map((p) => ({ id: p.id, name: p.name, timing: timingOf(p.anim) }));
  }
  const timingOf = (a) => {
    const t = a.effect.getTiming();
    const c = a.effect.getComputedTiming();
    return { delay: t.delay || 0, duration: typeof c.duration === "number" ? c.duration : 0, iterations: c.iterations, easing: t.easing, fill: t.fill };
  };
  // after a state is applied or removed: transitions finished, animations it started cancelled (the state's still look)
  function still() {
    for (const a of document.getAnimations()) {
      if (typeof CSSTransition !== "undefined" && a instanceof CSSTransition) { try { a.finish(); } catch (e) { a.cancel(); } }
      else a.cancel();
    }
    void document.body.offsetHeight;
  }
  let moving = [];
  const endOf = (a) => {
    const t = timingOf(a);
    return Math.max(0, t.delay + t.duration);
  };
  // the animations a change just started, paused at 0; span = the longest delay + first iteration
  function motionStart() {
    moving = document.getAnimations().filter((a) => a.playState !== "finished" && a.playState !== "idle");
    for (const a of moving) { a.pause(); a.currentTime = 0; }
    const span = moving.reduce((m, a) => Math.max(m, endOf(a)), 0);
    return { count: moving.length, span, items: moving.map((a) => ({ id: keyOf(a), kind: a.constructor.name, what: a.transitionProperty || a.animationName, ...timingOf(a) })) };
  }
  function animStart(id) {
    moving = parked.filter((p) => p.id === id).map((p) => p.anim);
    for (const a of moving) { a.play(); a.pause(); a.currentTime = 0; }
    return { count: moving.length, span: moving.reduce((m, a) => Math.max(m, endOf(a)), 0) };
  }
  function seek(t) {
    for (const a of moving) a.currentTime = t;
    void document.body.offsetHeight;
  }
  function motionEnd(cancel) {
    for (const a of moving) {
      if (cancel || !(typeof CSSTransition !== "undefined" && a instanceof CSSTransition)) a.cancel();
      else { try { a.finish(); } catch (e) { a.cancel(); } }
    }
    moving = [];
    void document.body.offsetHeight;
  }

  // ------------------------------------------------------------------------------------------------ keyframes
  const splitDecls = (text) => {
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
          value = value.replace(/\s*!\s*important\s*$/i, "");
          out.push({ name: d.slice(0, k).trim().toLowerCase(), value, important });
        }
      }
    }
    return out;
  };
  const px = (s) => parseFloat(s) || 0;
  function keyframesRules() {
    const rules = new Map();
    const walk = (list, applies) => {
      for (const r of list) {
        const t = r.constructor.name;
        if (t === "CSSKeyframesRule") { if (applies) rules.set(r.name, r); }
        else if (t === "CSSMediaRule") walk(r.cssRules, applies && matchMedia(r.media.mediaText).matches);
        else if (t === "CSSSupportsRule" || t === "CSSLayerBlockRule") walk(r.cssRules, applies);
        else if (t === "CSSImportRule") { try { if (r.styleSheet) walk(r.styleSheet.cssRules, applies); } catch (e) { /* cross-origin */ } }
      }
    };
    for (const sh of document.styleSheets) { try { walk(sh.cssRules, !sh.media || !sh.media.mediaText || matchMedia(sh.media.mediaText).matches); } catch (e) { /* cross-origin */ } }
    return rules;
  }
  function framesOf(rule, el, pseudo) {
    const cs = getComputedStyle(el, pseudo || null);
    const parentSize = px(getComputedStyle(pseudo ? el : el.parentElement || el).fontSize);
    const ownSize = px(cs.fontSize);
    const remBase = px(getComputedStyle(document.documentElement).fontSize);
    const frames = [];
    for (const kf of rule.cssRules) {
      const offsets = kf.keyText.split(",").map((s) => s.trim().toLowerCase()).map((s) => (s === "from" ? 0 : s === "to" ? 1 : parseFloat(s) / 100));
      const style = {};
      let easing = null;
      for (const d of splitDecls(kf.style.cssText)) {
        let value = d.value;
        if (/var\(/i.test(value)) value = H.resolveVars(value, cs);
        if (!value) continue;
        if (d.name === "animation-timing-function") { easing = value; continue; }
        // (M5) env() kept as written
        const env = H.envOut(value);
        for (const [lh0, v0] of H.expand(d.name, env ? env.value : value)) {
          const lh = H.physical(lh0, cs);
          style[lh] = H.envBack(H.absolutize(v0, lh === "font-size" ? parentSize : ownSize, remBase, { el, lh }), env && env.map);
        }
      }
      for (const o of offsets) frames.push(easing ? { offset: Math.round(o * 1e6) / 1e6, style, easing } : { offset: Math.round(o * 1e6) / 1e6, style });
    }
    frames.sort((a, b) => a.offset - b.offset);
    return frames;
  }
  function keyframes() {
    const rules = keyframesRules();
    const out = {};
    const sig = {};
    const rename = [];
    for (const el of document.querySelectorAll("[data-h2f-id]")) {
      for (const pseudo of [null, "::before", "::after"]) {
        const cs = getComputedStyle(el, pseudo);
        if (!cs.animationName || cs.animationName === "none") continue;
        if (pseudo && !H.pseudoContent(cs)) continue;
        for (const name0 of cs.animationName.split(",").map((s) => s.trim())) {
          const name = name0.replace(/^["']|["']$/g, "");
          const rule = rules.get(name);
          if (!rule) continue;
          const frames = framesOf(rule, el, pseudo);
          const s = JSON.stringify(frames);
          if (!(name in out)) { out[name] = frames; sig[name] = s; }
          else if (sig[name] !== s) {
            const alt = name + "@" + idOf(el) + (pseudo || "");
            out[alt] = frames;
            rename.push({ id: idOf(el) + (pseudo || ""), from: name, to: alt });
          }
        }
      }
    }
    return { keyframes: out, rename };
  }

  // (perf) a hash of every computed value of an element and its ::before/::after (and ::placeholder): an element a
  // condition leaves with the same hash needs no cascade (its entry would be empty)
  const fnv = (s) => { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619); } return h >>> 0; };
  const csSig = (cs) => { let s = ""; for (let i = 0; i < cs.length; i++) s += cs.getPropertyValue(cs[i]) + "|"; return s; };
  function sigs(ids) {
    const out = {};
    for (const id of ids || Array.from(document.querySelectorAll("[data-h2f-id]"), idOf)) {
      const el = byId(id);
      if (!el) continue;
      let s = csSig(getComputedStyle(el)) + "#" + csSig(getComputedStyle(el, "::before")) + "#" + csSig(getComputedStyle(el, "::after"));
      if (el.matches("input, textarea")) s += "#" + csSig(getComputedStyle(el, "::placeholder"));
      out[id] = fnv(s);
    }
    return out;
  }
  // ids a rule inside @media (prefers-color-scheme) reaches (state and pseudo-element parts taken out): their winners can
  // change under the scheme while their computed values stay
  function schemeIds() {
    const out = new Set();
    const strip = (s) => (s.replace(/:not\(:(checked|disabled|enabled|placeholder-shown)\)/gi, "").replace(/:(hover|active|focus-visible|focus-within|focus|checked|disabled|enabled|placeholder-shown)(?![-\w])/gi, "").replace(/::?(before|after|placeholder|marker|selection|-webkit-[\w-]+)/gi, "").replace(/[>+~]\s*$/, "").trim() || "*");
    const walk = (rules, inScheme) => {
      for (const r of Array.from(rules)) {
        const scheme = inScheme || (r.conditionText !== undefined && /prefers-color-scheme/i.test(r.conditionText));
        if (scheme && r.selectorText) {
          try { document.querySelectorAll(strip(r.selectorText)).forEach((e) => { const id = idOf(e); if (id) out.add(id); }); } catch {}
        }
        if (r.cssRules) walk(r.cssRules, scheme);
      }
    };
    for (const sh of Array.from(document.styleSheets)) { try { walk(sh.cssRules, false); } catch {} }
    return Array.from(out);
  }
  window.__h2s = { staticOpeners, probeDiff, openStates, probeBack, declaredClosers, closerCandidates, pointLabel, declaredOpeners, openerCandidates, probeBegin, probeAim, probeWatch, probeRead, probeClose, probeReset, isDialog, undoMutations, plan, partsFor, snapParts, deltaParts, toggle, untoggle, userPrep, userDone, attrSnap, toggleErrors: () => toggleErrors.slice(), buildSome, textsOf, rest, still, motionStart, animStart, seek, motionEnd, keyframes, splitDecls, sigs, schemeIds, ORDER };
})();
