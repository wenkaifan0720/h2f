# h2f

Deterministic HTML/CSS-to-Flutter compiler.

Compiles plain HTML/CSS pages, multi-page static sites, or pre-resolved page JSON (versions 1–3) into clean, responsive, interactive Flutter packages (`flutter analyze --fatal-infos --fatal-warnings` clean) for any screen width (`390` / `768` / `1024` / `1440px` and live viewport resizing).

## Quick Start (CLI)

### Standalone Native Binary (No Source Checkout Needed)

Build self-contained `h2f` (Dart AOT) and `h2f-reader` (Bun single-file) binaries:

```bash
# Build into ./dist/ (h2f + h2f-reader)
./scripts/build-cli.sh

# Optionally install into a prefix (symlinks <prefix>/bin/h2f -> <prefix>/libexec/h2f/h2f)
./scripts/build-cli.sh --install "$HOME/.local"

# Run anywhere without the repository checkout
h2f --version
h2f convert /path/to/site --layout modular --widths 390,768,1024,1440 -o /path/to/out_pkg
```

### Running from Source

```bash
# Single HTML page (or folder of nested HTML/CSS/images/SVGs)
cd emitter
dart run bin/h2f.dart convert /path/to/site -o /path/to/out_pkg

# Clean modular Flutter package layout + explicit responsive widths
dart run bin/h2f.dart convert /path/to/site \
  --widths 390,768,1024,1440 \
  --layout modular \
  --name my_ui_pkg \
  -o /path/to/out_pkg

# Standalone HTML + external stylesheet(s) applied in order
dart run bin/h2f.dart convert page.html theme.css overrides.css -o /path/to/out_pkg
```

### Supported Inputs

- **HTML files** (`.html` / `.htm`), including HTML fragments, `<base href>`, relative & root-relative (`/styles.css`, `../assets/hero.jpg`), `<link media>` / `@import` / `<style media>`, CSS custom properties (`--*`), `@layer`, `@property`, CSS nesting, and external `<svg><use href="sprite.svg#id">`.
- **Pure UI-JSX / TSX files** (`.jsx` / `.tsx`), including bare Paper `get_jsx` snippets and multi-file declarative component screens with confined relative imports, `.map()` loops, pure conditionals, inline `style={{...}}`, SVG props, and in-process **Tailwind CSS v4** compilation — statically validated to forbid React hooks other than a bounded `useState`, side effects, and arbitrary JS logic (see [Components, callbacks and state](#components-callbacks-and-state)). Programmatic reader consumers should use `readPageAsync(...)` (or call `await prepareTailwind()` once before synchronous `readPage(...)`).
- **Standalone CSS files** (`.css`), applied in order alongside HTML/JSX inputs.
- **Project directories**, discovering HTML and Pure UI-JSX screens recursively (automatically skipping imported helper component modules via Babel's runtime import graph; pass `--html-only` in mixed directories containing unrelated stateful React code) while skipping `.git`, `node_modules`, `build`/`dist` (unless explicitly passed as the input directory), symlink cycles, external directory symlinks, and the output directory (direct escaping screen file symlinks are rejected before reading).
- **Pre-resolved `page.json`** files or folders.

### Key CLI Options

| Flag | Description |
|---|---|
| `-o, --out <dir>` | Output Flutter package directory (required; refuses to clobber non-h2f directories or overlap inputs) |
| `--name <pkg>` | Dart package name (`snake_case`, validated) |
| `--viewport <WxH>` | Base viewport size (default: `390x844`) |
| `--widths <W,W,...>` | Sample widths for responsive `@media` ranges (default: `390,768,1440`) |
| `--site-root <dir>` | Project root for resolving `/...` and `../` asset URLs |
| `--fonts-dir <dir>` | Local font cache directory |
| `--layout flat\|modular` | Output structure under `lib/src/` (`flat` default; `modular` groups `theme/`, `components/`, `screens/`, `runtime/`) |
| `--no-states` | Skip interactive CSS states (`:hover`, `:checked`, `:focus-visible`, etc.) |
| `--no-tailwind` | Disable in-process Tailwind CSS compilation for `.jsx`/`.tsx` inputs |
| `--html-only` | Scan directories for `.html`/`.htm` files only (ignore `.jsx`/`.tsx` files in mixed projects) |
| `--no-web-links` | Emit lightweight `RouteScope` callbacks instead of external `HtmlRequest` wrappers |
| `--platforms <list>` | Generate preview app platforms via `flutter create` (e.g. `web,macos`) |

Every converted package includes `h2f_manifest.json` (screen classes, entry/style/part files, responsive bands, assets, and each screen's typed contract), a smoke test in `test/screens_test.dart`, and a runnable preview app in `example/`.

## Components, callbacks and state

An authored JSX component becomes one widget with the props its author gave it. Styling that follows from a boolean prop stays inside the widget (`selected`, not four colours), an optional text is one nullable parameter, and components used by several screens are shared.

```tsx
function Row({ item, onSelect }: { item: Item; onSelect?: (id: string) => void }) {
  return <button onClick={() => onSelect?.(item.id)}>{item.title}</button>;
}
```

- **Callbacks keep their payload.** `Row` above is emitted with `ValueChanged<String>? onSelect` and `String itemId`. A callback goes up to the screen's constructor, also where no caller handles it, so no declared callback is an empty closure. Arguments must be scalars known on the page. An item of a list passed whole is known by its `key`; any other object is left out. One handler binds one callback; the reader warns of others.
- **Fields and forms.** `onChange` of an input, a textarea or a select calls back with the new value (a `bool` for a check box), and `onSubmit` of a form is called by its submit button and by Enter in a text field. Other events are dropped with a warning.
- **State is bounded.** `const [open, setOpen] = useState(false)` at the top of a component, with a literal boolean, integer, string or `null`. A handler sets a value known on the page (`setTab(tab.id)`) or toggles (`setOpen(!open)`, `setOpen(v => !v)`). The reader renders the screen in each state it can reach, at most 256 of them, and refuses anything else with `FORBIDDEN_HOOK`. State that follows what a user types belongs to the app: use `onChange`.
- **Presses** are css_box's `TapAction`, which works from the keyboard, under `Semantics` with the control's label.

## Page IR and emission metadata

The static reader writes `h2f.page/3`. The Dart decoder accepts majors 1, 2, and 3, legacy numeric `2`, and page fixtures without a header. Other explicit formats raise `FormatException`. Pass `PageResources` to `Page.fromJson` or supply a `resources` object in JSON to use resolved fonts and pictures without ambient font or picture discovery. Picture metadata can supply just `aspectRatio`.

The reader emits physical edges in `style` for layout consumers and preserves their winning logical declarations in `logicalStyle`. The emitter also accepts hand-written logical edges in `style` and resolves them using inherited `direction` and `writing-mode`. Optional `uaProperties` lists browser defaults so diagnostics can distinguish them from authored CSS. Ranges, states, and range-specific states can change `attrs`, `vars`, `parts`, `control`, and `svg`. A null attribute, variable, or part removes that entry. A changed part replaces its earlier snapshot. Controls and SVGs are complete replacements.

```dart
final result = emitPagesDetailed(pages, outputDirectory, const Options(
  reservedNames: {'Barcode', 'Episode', 'AppIcon'},
  foldRepeats: true,
));
final manifestJson = jsonEncode(result.manifest);
final decisions = checkTargetCapabilities(pages.first, TargetProfile.widgetkit);
```

`emitPages` returns the same `Emitted` object shape. Its immutable `h2f.manifest/2` snapshot records icon and picture uses at `preFactor` and `postFactor`, glyphs, fonts, declarations, component parameters, repeat rows, runtime dependencies, screens, and diagnostics. The `usesCssBoxRuntime` flag covers responsive and theme extensions, interaction helpers, navigation, and form controls, including locally bundled implementations. Version 2 adds `contracts`, one per screen, and changes nothing version 1 had: `fields` (the props of component instances, by path), `repeatTables` (each list with its `itemKey`, row ids, field types and sample rows), `componentSchemas` (module, emitted widget, props with their types, defaults and variants, and callbacks with their parameters), `actions` (each callback of the screen with its Dart type and the controls that call it), and `states`. The CLI package inventory in `h2f_manifest.json` keeps `schemaVersion` 1 and has the same contract under each screen's `contract`. Cross-screen factoring skips controls by default. Set `factorInteractiveComponents: true` when the host can wire the shared controls.

A `hostSlot` names the host builder and its arguments. A `hostRepeat` can provide a collection, index variable, selection expression, and measurement keys. The host supplies those identifiers in the generated screen's scope. This example calls `shell.tab(context, index: i, itemId: tabs[i].id, selected: selected == i, title: tabs[i].title, onTap: onSelect)` for each index. Legacy `slotExpr` and `slotLoop` remain supported.

```json
{
  "hostSlot": {
    "role": "tab",
    "owner": "shell",
    "params": {"title": {"ref": "tabs[i].title"}},
    "actionId": "onSelect"
  },
  "hostRepeat": {
    "collection": "tabs",
    "itemVar": "i",
    "itemId": "tabs[i].id",
    "selectionPredicate": "selected == i"
  }
}
```

The Flutter, SwiftUI, WidgetKit, Compose, and Glance profiles classify features as supported, fallback, or rejected. Code generation targets Flutter.

## Repository Layout

- `reader/` — Fast static HTML/CSS cascade, selector, state, and responsive-range reader (Bun/TypeScript, default frontend).
- `emitter/` — Dart `package:h2f` compiler that lowers page IR versions 1–3 into Flutter widget code (depends on [`css_box`](https://pub.dev/packages/css_box) from pub.dev).
- `resolver/` — Headless Chromium DOM & CSS resolver (`h2f.page/2` JSON, reference oracle & Drip integration exports).
- `tools/dev_audit/` — End-to-end visual fidelity, live viewport resize, and interactive click parity auditor.
- `guard/` & `conformance/` — Visual regression scoring and WPT/Taffy conformance harnesses.

## Consuming `h2f`

- **TypeScript / Bun (`reader` & `resolver`):**
  ```json
  "dependencies": {
    "h2f": "github:wenkaifan0720/h2f#<commit>"
  }
  ```
- **Dart (`emitter`):**
  ```yaml
  dependencies:
    h2f:
      git:
        url: https://github.com/wenkaifan0720/h2f.git
        path: emitter
        ref: <commit>
  ```

## Development & Verification

```bash
# Dart emitter analysis, source lint, and tests
cd emitter && dart pub get --enforce-lockfile && dart analyze && dart run tool/source_lint.dart && dart test

# Static reader tests (Bun)
cd reader && bun install --frozen-lockfile && bun test

# Resolver bundle check (Bun)
bun build resolver/src/resolve.ts resolver/src/bench.ts --target=bun --external playwright-core --external pngjs --outdir=/tmp/h2f-check
```
