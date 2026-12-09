# h2f

Deterministic HTML/CSS-to-Flutter compiler.

## Layout

- `resolver/` — Headless Chromium DOM & CSS resolver (`h2f.page/2` JSON).
- `emitter/` — Dart `package:h2f` compiler that turns resolved `page.json` into Flutter widget code (emitted code depends on [`css_box`](https://pub.dev/packages/css_box) from pub.dev).
- `reader/` & `reader-compare/` — Static CSS reader and resolver comparison tools.
- `guard/` & `conformance/` — Visual regression scoring and WPT/Taffy conformance harnesses.

## Consuming `h2f`

- **TypeScript / Bun (`resolver`):**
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

## Development

```bash
# Dart emitter analysis & tests
cd emitter && dart pub get && dart analyze && dart test

# Resolver tests (Bun)
cd resolver && bun install && bun test
```
