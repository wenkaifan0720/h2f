# Comparing reader output

Run from the checkout root with Bun. The comparator reads FORMAT v2.5 `page.json` files. The command needs no browser or package installation.

```sh
bun h2f/reader-compare/src/cli.ts candidate/page.json answer/page.json --json diff.json

bun h2f/reader-compare/src/cli.ts --set page-ids.txt \
  --candidates reader-output --answers fixtures/v2/dev --out comparison
```

Each batch input directory holds `<id>/page.json`. Supply one ID per line, a JSON array of IDs, or IDs directly after `--set`. Batch writes `<id>.diff.json` for every completed comparison and `summary.json` with aggregate counts, per-page results and read or execution errors. Exit codes are 0 for equality, 1 for differences and 2 for an input or execution error. A missing input is recorded and the batch continues.

## Reading a report

- `elements` gives both IDs, both source tag paths and the matching method. Corresponding preorder IDs identify elements at the same source position. If numbering shifts, siblings align by tag and occurrence within their matched parent. A remaining pair in the same ordinal slot can expose a changed tag. `childIndex` measures actual order among all children, including text. Pseudo-elements align by their owner's named pseudo slot.
- `differences` gives the raw candidate and answer values for each property under its condition. `{"absent":true}` marks a missing value. Page-wide fields such as a font face use `$page`. ID references in state keys, state indexes, frame, opener lists and qualified animation names follow the element pairing.
- `features.family`, `features.condition` and `features.selector` count matching and eligible CSS declarations. `features.combination` crosses those three dimensions. Each declaration present on either side is eligible once per element, condition and declaration map. Candidate-only declarations therefore count as misses. FORMAT retains the element, pseudo-element, control part and state owner. Original stylesheet selectors such as `.card > p` cannot be recovered from a saved answer.
- `features.fields` counts all other compared fields too, including attributes, literal text, picture IDs and natural dimensions, font descriptors and content, control metadata, and the declarations themselves. Pictures use the references and size metadata recorded in the JSON. For each font face the comparator reads the file and compares its SHA-1 digest, family, weight or weight range, style, stretch and supplied range. File names and collection provenance do not affect equality. A relative font path resolves beside its own page JSON. An unreadable file produces an input error.
- Widths are integer CSS pixels. Both sides' bounds partition the comparison into inclusive intervals. Each interval compares its own sparse changes, including nested states. Base, dark scheme, combined owner states, starting styles, control parts and keyframe stops have their own locations. A single erroneous base winner produces one mismatch even when multiple conditions inherit it.
- `validation` contains the resolver's independent FORMAT diagnostics for each input. These cover requirements such as preorder numbering and the local availability of referenced files. `equal` and the difference exit code describe the aligned content. Inspect the diagnostics as well when qualifying reader output.

The comparator normalizes CSS numbers to five decimal places, unitless length zero and zero px, common sRGB color spellings, comma spacing, transition and animation time units, and quoted picture URLs. Quoted CSS strings, text runs, SVG markup, untyped custom-property values, selector-sensitive attributes, percentages and explicit resets keep their distinctions. It compares JSON numbers with an absolute tolerance below one millionth. Font lists align by face descriptors. The state index groups membership by owner, and opener and closer lists retain document order.

Equivalent home-directory and `w2f_local` paths compare across machines. For different checkout or staging roots, pass `--candidate-root /machine-a/project --answer-root /machine-b/project`. Source paths retain their directories within each root. The harness resolves filesystem aliases such as macOS `/var` and `/private/var` before mapping the staged source.

## Comparator proofs

```sh
bun h2f/reader-compare/src/prove.ts path/to/page.json --json proof.json
bun h2f/reader-compare/src/prove.ts --set page-ids.txt --answers fixtures/v2/dev --json proofs.json
bun test h2f/reader-compare/test
```

The proof compares the saved answer to itself and to a reserialization with reordered keys, then runs **20 seeded changes, one removal and one addition**. Each trial starts from the same content and predicts the full source tag path, ID, declaration, condition and before/after values before comparison. Success requires exactly that one difference. The seed defaults to 1130. Pass `--seed <uint32>` to replay a different sample. The page ID determines a separate random stream, so batch ordering does not affect the targets.

The sampler gives priority to new condition kinds, descendant elements, property families, deep nodes and distinct elements. It selects existing declarations without replacement until it exhausts them. The JSON report lists every trial's expected and actual differences. Extra saved-page checks cover any family or concrete condition (including width bounds and state owners) outside the 22 trials. For a page missing width, state, dark or keyframe declarations, `conditionControls` records a separate trial on a copy with that condition added to both sides. The saved-page counts cover only declarations compared against the original answer. An input needs at least one existing declaration for a change and a removal.

## Running a source reader

The macOS harness starts one sandboxed reader process per source. Its working directory holds the staged HTML and local assets. The OS permits filesystem reads of that job, the staged reader code, the executable and system runtime resources. The reader can write only its job output and temporary files. Network access is denied. After the reader exits, the parent loads the answer and compares it. Each report survives removal of the temporary job.

```sh
bun h2f/reader-compare/src/harness.ts --sources sources.json \
  --answers fixtures/v2/dev --out comparison --temp /path/to/scratch/tmp \
  --runtime /path/to/reader -- bun '{runtime}/src/cli.ts' '{input}' -o '{out}'
```

Supply the reader's own arguments after `--`. The harness substitutes the staged HTML file for `{input}` and a directory for `{out}`. The reader must write `{out}/<id>/page.json`, where `<id>` is the staged HTML file's basename without its extension (the h2f reader's layout for one page or many). Set `--timeout` in milliseconds to override the 60-second per-page limit. The temp directory must exist.

For matching file stems and fixture IDs, `--sources` accepts a newline-delimited list of HTML files. A JSON manifest can map different IDs, define the site's root for shared assets and locate external picture stores. Paths resolve relative to the manifest. Extra `assets` paths resolve under that source's `root`, which defaults to the HTML directory.

```json
[
  {
    "id": "ios__dark__example",
    "html": "site/ios/dark/example.html",
    "root": "site",
    "pictures": "shared/pics",
    "assets": ["fonts/ReaderFallback.ttf"]
  }
]
```

The harness follows local image, srcset, inline style, stylesheet, CSS import and CSS URL references recursively. It stages referenced `picture:<id>` files under `pics/` from the configured store or the source root's `pics/`. List additional local CSS, image or font dependencies in `assets` for reader-specific lookup. A missing local dependency is a per-page error. Remote dependencies need local source inputs for an offline comparison.

A standalone Bun script or executable can run directly. For a multi-file reader, `--runtime` stages code, native modules, WebAssembly, the reader's UA stylesheet and the package, TypeScript, CSS keyword, initial value and font manifests once. Use an installed reader package with ordinary files or a self-contained bundle for linked dependencies. The harness runs the current Bun executable with auto-install disabled. Its regression test runs a multi-file Bun reader through a symlinked temporary directory, resolves CSS imports, checks the staged input directory and verifies that opening the answer by its absolute path is denied.
