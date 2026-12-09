# h2f resolver (lane R)

Turns an HTML page into `page.json` (FORMAT v2, h2f.page/2: every v1.4 field, plus states, motion and the dark scheme)
using Chrome's own cascade over CDP, and writes the guard's Chrome oracle (boxes + screenshots per width, and with
`--states` per state and per motion frame).

```sh
bun install
bun src/cli.ts resolve <page.html> --out <page folder> [--widths 375,390,430]
bun src/cli.ts batch --list <list> --set <name> [--fixtures <root>] [--widths …]
    [--root <dir>]            # list paths are relative to <dir>: general pages (html is e0, site root served, ranges)
    [--check]                 # cascade check: every winner against Chrome's computed value
    [--computed <dir>]        # computed snapshot of every element per width (for rebuild --computed)
    [--no-ranges] [--no-range-text]
    [--states]                # v2: states (CDP forced pseudo-classes, toggles), dark scheme, motion, and each range
                              #     width under each state (ranges[i].states); oracle.json; same-byte frames hard-linked
    [--net] [--offline]       # pages that fetch from other hosts (CDN CSS/JS, icon fonts): fetched once into
                              #     <page>/net/ (index.json) and served from there; --offline: the cache only
    [--clock <local time>]    # the page clock fixed (Date, timers' notion of now)
    [--freeze]                # wait for network idle and a still DOM and stylesheet (Tailwind CDN builds CSS at
                              #     runtime), then stop the page's scripts: the DOM after load, P3's starting point
    [--page-timeout <s>]      # give a page up after <s> s (its Chrome closed, a fresh one for the next page)
    [--v21]                   # v2.1 into a folder resolved before (same flags as then): base tree built again, class/
                              #     colspan/rowspan/open, vars and system faces merged into page.json; oracle untouched;
                              #     the log counts additions and any drift from the base build (upgradeDrift: first 20)
bun src/validate.ts <set or page folder>… [--widths …]        # FORMAT v1.4 / v2 / v2.1 + oracle files (states, motion frames)
bun src/rebuild.ts <set> --out <scratch set> [--widths …] [--computed <dir>] [--ignore-range-text] [--states]
    # round trip: page.json alone → Chrome, ranges applied per width; score it with ../guard/score;
    # --computed compares every computed longhand with the original's (<out>/computed.json); --states draws every
    # oracle state frame from the FORMAT v2 composition (compose.ts) as boxes.flutter.<w>@<key>.json
bun src/derive-looks.ts --packs <looks/packs> --out <dir>     # state fixtures cut out of the looks studies
H2F_PROBE=<id>@<w> [H2F_PROBE_BISECT=1]                       # resolve/rebuild: line rects, word widths, fonts of one element
H2F_TRACE=1|2                                                 # resolve: time per step and per states phase (2: per condition)
bun src/link-oracle.ts <new set> <old set>                    # hard-link unchanged base oracle files to an older set's
bun src/diff-pages.ts <old set> <new set>                     # what changed between two page.json trees, classified
bun src/fontmap.ts                                # rewrites fonts.json from the corpus (drip's stand-in rule)
```

- `src/harness.ts` the page Chrome loads (drip's standalone phone page, chrome placeholders, stand-in font lists, pictures)
- `src/inpage.js` ids, cascade winners (author + browser-default, var(), shorthands → longhands, logical → physical,
  em/rem → px), text, svg, boxes, media bounds and features, cascade check, computed snapshots
- `src/states.js`, `src/states.ts` (v2) state owners from selectors, conditions (one owner, same-owner pairs, owner chains,
  dark scheme and each condition under it), entries and combined keys where layering differs, keyframes, motion
  (WAAPI pause and seek at 0/25/50/75/100%)
- `src/compose.ts` FORMAT v2 composition: an element's style at a width under a state key (base, ranges, layered
  states, the range's states); the range × state pass diffs Chrome against it, rebuild --states draws from it
- Oracle frames are hard links where their bytes are equal: replace such a file, never write into it in place
- `src/sfnt.py` WOFF/WOFF2 → TrueType/OpenType for page fonts and data: URL faces
- `src/sysfaces.py` (v2.1) the system faces (PostScript name → file, weight, style, index in a collection) under
  /System/Library/Fonts, /Library/Fonts, FontServices' Reserved and the downloaded font assets (PingFang); fonts lists
  the ones CDP getPlatformFontsForNode says drew the base page's text
- page.json is written atomically (temp file, then rename): a reader never sees half a file
- `src/resolve.ts` CDP (CSS.getMatchedStylesForNode, getPlatformFontsForNode, DOM.getBoxModel), serving (site files,
  Google Fonts as local TrueType, page fonts, other hosts blocked or with --net cached), fonts used, ranges, page.json, oracle
- `src/fontmap.ts`, `fonts.json` the font map; `src/paths.ts` inputs (env: H2F_CORPUS, H2F_MEDIA_CORPUS, H2F_FIXTURES, H2F_CHROME)

## Hooks: marking a host's expanded placeholders (FORMAT v2.2)

A page whose host expanded placeholders (the design bench's `expandChrome`) marks the root of each expansion with two
attributes:

```html
<svg data-h2f-hook="icon" data-h2f-hook-attrs='{"name":"plus","size":"20","color":"#D9531E","weight":"2.2"}' …>
<div data-h2f-hook="tab-bar" data-h2f-hook-attrs='{"on":"0","flow":""}' layer-name="Tab bar" …>
```

- `data-h2f-hook` is the placeholder's tag (`status-bar`, `tab-bar`, `home-indicator`, `icon`).
- `data-h2f-hook-attrs` is the placeholder's own attributes as a JSON object. A bare attribute such as `flow` is `""`;
  `{}` when there are none. It may be left out (then `{}`).
- The resolver writes them into page.json as `"hook": {"tag": …, "attrs": {…}}` on that element. Neither attribute
  goes into `attrs` or into an svg's markup.
- The score treats an element whose `hook.tag` is `status-bar`, `home-indicator`, `tab-bar` or `icon` as hooked:
  its descendants are left out.
- Lane I adds the same two attributes in drip's `expandChrome` and runs this resolver in the handoff. The bench
  fixtures (`src/bench.ts`) add them from outside the bench, so both paths give the same page.json.
- `src/bench.ts` also marks the regions the bench's shell made from the screen tags (the root div: `screen`;
  `Head`: `screen-head`; `Content`: `screen-body`; `Dock`: `screen-dock`; `Layer`: `screen-layer`). Those
  hooks only mark the region: the score still counts what is inside it.

A host page's sidecar `<page>.host.json` (written by `src/bench.ts`) gives the resolver:
- `board`: the id of the host's board, whose one child is the root;
- `routes`: path and query, each answered from a file (`/api/font?file=…`, `/api/runs/<run>/pictures/<id>`; such a
  picture is read back as `picture:<id>`);
- `darkSource`: the page's dark scheme comes from a second rendering, merged afterwards
  (`bench.ts merge-dark`), so the emulated scheme is left out.

## Width sweep (M5)

The oracle's boxes at many widths, for breakpoint and fluid-layout bugs between the three oracle widths.

    bun src/cli.ts batch … --sweep 320:1920:20               # with a normal run
    bun src/cli.ts batch … --sweep 320:1920:20 --sweep-only  # into page folders resolved before (same flags as then)

- `--sweep from:to:step` or a list of widths. The live page is measured at each width in its base state, with no
  shots, at the oracle's height (844), with the frame rule applied as at `--widths`. Only the viewport (and, for a frame page, the root
  width) changes; media queries and fluid sizes apply as in Chrome.
- **Output:** `boxes.chrome.sweep.json` = `{"widths": [...], "height": 844, "boxes": {"<w>": {"<id>": [x, y, w, h]}}}`.
  - It is read the same way as `boxes.chrome.<w>.json`: the same element ids, ::before/::after included. No-box elements and br are left out.
  - Hook descendants stay in; score leaves them out, so a change to which hooks count needs no new sweep.
  - Written atomically.
- **`--sweep-only`:**
  - loads the page and builds its tree;
  - checks that every element id and tag equals the page.json's;
  - writes only the sweep file. No ranges, states, oracle frames, page.json or pictures are written.
- **Widths in use:** 320–1920 step 20 (81) for responsive sets (general, general-heldout, wild, wild-heldout).
  320–480 step 10 (17) for frame-rule sets (bench, bench-heldout, dev, heldout).
- **Checking:**
  - `validate.ts --sweep <spec>` requires the file with those widths. A sweep file present is checked either way.
  - `score.ts` reads `boxes.flutter.sweep.json` (same layout) and reports a `sweep` section:
    - `edges_ok` over compared elements;
    - `edges_ok_of_chrome` over every Chrome element at every sweep width, where a width with no Flutter boxes counts as wrong;
    - per width across the set;
    - per page, the 10 worst widths.

## Viewport, XHTML, env() (M5, for lane I's WPT run)

- **Viewport:** `--viewport WxH` (resolve and batch; ResolveOpts.viewport) sets the browser context, every width's
  height, the shot clip, the boxes' `height`, page.json's `viewport` and the base width (the range holding it is the
  base). The frame rule takes a root fixed at that size. Default 390x844. WPT runs at `--viewport 800x600` with
  `--widths 800`.
- **XHTML:** `.xht` and `.xhtml` pages are served as `application/xhtml+xml`, so a `<style>`'s CDATA section is
  markup, not CSS. The resolver's own face sheet goes in a commented CDATA section; a page with no head gets one inside
  its html tag. A page Chrome cannot parse fails with `XHTML parse error: …` (Chrome's message).
- **env()** (FORMAT v2.3) is kept as written: `padding-bottom: calc(96px + env(safe-area-inset-bottom))`.
  - A shorthand holding env() is pending substitution in the CSSOM, as with var(): its longhands read "". Before, the
    whole declaration was lost (pulse-fitness: .main's padding at 390).
  - Now each env(…) stands in as a sentinel length (0.1234nn vmin) while Chrome expands the declaration, and is written
    back into each longhand.
  - Where Chrome merged the sentinel into another vmin term of a calc(), Chrome's value is written, with a note.

## sourceBytes, --page-only, --bytes-only (M5, FORMAT v2.3)

- Every page.json gets `sourceBytes` = `{html, css, svg}`, non-whitespace bytes (UTF-8; space, tab, CR, LF and form
  feed left out):
  - **html** is the page's HTML file.
  - **css** is every author stylesheet the page applied, read after load (and after --freeze settles):
    - a `<style>` counts as written in the HTML: its served text maps back to the source's block, past the stand-in
      faces and rewritten addresses;
    - a linked or imported sheet counts the bytes served at its address before the resolver's rewriting. For Google
      Fonts, that is the resolver's own @font-face sheet standing in for Google's;
    - a sheet built at run time (a script's `<style>`, insertRule, adoptedStyleSheets) counts its CSSOM text;
    - the resolver's own sheets (`data-h2f-own`) are left out.
  - **svg** is the outermost `<svg>…</svg>` spans in the HTML file.
- `--bytes-only` merges only sourceBytes into a page folder resolved before. Use the same flags as then; the page's
  elements are checked. `--sweep-only` and `--v21` merge it too.
- `--page-only` writes page.json again (base, ranges, states), atomically, and leaves the oracle (frames, oracle.json)
  and pictures as they are. Use it for a change that moves no pixel, such as env() kept as written.
  - The page's elements must equal its page.json's, and its state keys must equal oracle.json's. Otherwise nothing is
    written.
  - Motion is not detected again; oracle.json keeps it.

- **env() in a custom property** (`--safe-top: env(safe-area-inset-top, 0px)`): Chrome computes the property to what
  env() gives here (0px). When a custom property has exactly one env() text among its declarations, and its computed
  value equals what that text computes to, var() substitution and tokens use the env() text instead
  (`envCustom`, inpage.js).

## FORMAT v2.4: units, pictures, @import, no hangs (M5)

- **Units in px.** `absolutize` (inpage.js) turns in, cm, mm, Q, pt and pc into px by their fixed ratios, and ex, ch, cap,
  ic and lh (and rex, rch, rcap, ric, rlh) by measuring: a probe element inside the element, with its font and line height
  inherited whatever the author's rules say, takes `width: 100<unit>`. For font-size the parent's font counts, for
  line-height's own lh the parent's line height, for the r- forms the root's. This works inside calc(), min(), max() and
  clamp() too, in every condition (ranges, states, keyframes). It leaves %, the viewport and container units, url() and
  strings alone.
- **Every image a picture.** The page reads an img's `src` (the candidate Chrome drew, `currentSrc`, when srcset or
  `<picture>` is in play) and the url() images of background-image, list-style-image, border-image-source,
  mask-image and content. Each address is taken as Chrome resolved it, against the sheet that wrote it. Before page.json is
  written, the resolver turns each address into a `picture:h2f-<sha1 of the bytes, 16 hex>`, the file written once to
  `<picsDir>/<id>.<ext>` (the kind sniffed from the bytes): .png, .jpg, .gif, .webp or .svg. An avif, bmp, ico, tiff or heic
  image is turned into png first (macOS sips), because Flutter cannot decode those on every platform. An img Chrome reports
  broken (a 404, a tiff Chrome cannot draw) loses its src. An address can be a file of the site, a host route, the net
  cache (another host's address or its /__h2f/net/ stand-in), or a `data:` URL decoded leniently: a bare % or < is taken
  as Chrome takes it. One that is none of these, or not a png, jpg, gif, webp, avif or svg, is left out with a note: an
  img loses its src, a url() becomes none. url(#id) stays. `--page-only` writes the new pictures too. validate.ts fails
  a src or url() that is not `picture:<id>`, a picture with no file in `--pics` (default `<page>/../../pics`) or one not .png/.jpg/.gif/.webp/.svg, and a
  unit v2.4 turns into px.
- **@import.** `fontFaceRules()` and `startingRules()` read imported sheets: WPT's `@import "/fonts/ahem.css"` faces get
  their files.
- **Broken images.** An img is broken only if it fails to load again. An svg with no size (`width="0"`) has no pixels
  but is not broken.
- **No hangs.** Every wait in `settle()` is capped: images 15 s, fonts 15 s, frames 2 s. resolvePage closes its own
  browser context after `timeoutS` (default 1800; batch's `--page-timeout` sets it, with the old race 15 s later as a
  backstop), so every wait on the page fails and it throws "page timeout after N s". A driver that calls resolvePage
  itself should pass `timeoutS`.
- **Natural sizes** (v2.4 addition). Page level: `"pictures": {"<id>": {"width", "height", "ratio"}}`, each picture's
  natural size at density 1, measured by Chrome on the file alone (served at `/__h2f/picid/<id>`: picsDir, else the
  catalog). An svg keeps a width or height only if it gives one in px (or as a bare number), plus its viewBox ratio
  (`svgNatural`). Each img that draws a picture carries `"natural"`: Chrome's naturalWidth and naturalHeight for that
  element, after the srcset density it used (all nulls when it drew none); an svg gets the picture's values. validate.ts
  checks both: every picture drawn has an entry and no entry is unused, every img with a picture has natural, and nothing
  else has one.
