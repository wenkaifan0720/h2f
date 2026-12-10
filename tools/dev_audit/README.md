# h2f Local Dev-Loop Audit Harness

Local-only multi-viewport + dark-mode + scroll + interaction + visual-MAE audit runner for `h2f` development loops (intentionally NOT wired into CI).

## What it checks
- **Resolve speed** (`reader` pure-TS vs `resolver` headless Chrome) and **emit speed**
- **Generated Dart compactness** (lines per screen, top classes, `isDark`, `Sticky`, `FixedLayer`, `0` unlowered `context.keyframes(`)
- **`dart analyze lib/`** cleanliness (`0` issues)
- **Multi-viewport visual parity** (`1280×900` Light, `1280×900` Dark, `390×900` Light): pixel MAE + vertical centroid delta vs Chrome Target HTML
- **Live scroll + sticky/fixed pinning** (`stickyTop`, `stickyLeft`, `fixedBottom`)
- **Live interactive clicks** via Flutter semantics tree (zero `pageerror` / console errors)

## Usage
```bash
# Fast Dart line-count + analyzer iteration (~10s):
bun tools/dev_audit/audit.ts --suite /path/to/suite.json --engine reader --skip-web

# Full multi-viewport Light/Dark visual + scroll + interaction audit (~90s):
bun tools/dev_audit/audit.ts --suite /path/to/suite.json --engine reader --out /tmp/audit_reader
bun tools/dev_audit/audit.ts --suite /path/to/suite.json --engine resolver --out /tmp/audit_resolver
```
