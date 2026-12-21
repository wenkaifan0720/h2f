#!/usr/bin/env bash
set -euo pipefail

# Build self-contained standalone native CLI binaries for h2f:
#   - h2f        (Dart AOT executable from emitter/bin/h2f.dart)
#   - h2f-reader (Bun single-file executable from reader/src/cli.ts)
#
# Usage:
#   ./scripts/build-cli.sh [--out <dir>] [--install <prefix>] [--archive <file.tar.gz>]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/dist"
INSTALL_PREFIX=""
ARCHIVE_PATH=""

usage() {
  cat <<'EOF'
Usage: scripts/build-cli.sh [options]

Builds self-contained standalone native binaries (`h2f` and `h2f-reader`).

Options:
  --out <dir>           Output directory for compiled binaries (default: <repo>/dist)
  --install <prefix>    Install binaries to <prefix>/libexec/h2f/ and symlink <prefix>/bin/h2f
  --archive <path>      Create a portable .tar.gz archive containing h2f and h2f-reader
  -h, --help            Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)
      if [[ $# -lt 2 ]]; then echo "error: --out requires a directory argument" >&2; usage >&2; exit 64; fi
      OUT_DIR="$2"
      shift 2
      ;;
    --install)
      if [[ $# -lt 2 ]]; then echo "error: --install requires a prefix argument" >&2; usage >&2; exit 64; fi
      INSTALL_PREFIX="$2"
      shift 2
      ;;
    --archive)
      if [[ $# -lt 2 ]]; then echo "error: --archive requires a file path argument" >&2; usage >&2; exit 64; fi
      ARCHIVE_PATH="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

DART_BIN="${H2F_DART:-$(command -v dart || true)}"
if [[ -z "$DART_BIN" && -n "${H2F_FLUTTER:-}" ]]; then
  DART_BIN="$(dirname "$H2F_FLUTTER")/dart"
fi
if [[ -z "$DART_BIN" || ! -x "$DART_BIN" ]]; then
  echo "error: dart executable not found (set H2F_DART or add Dart/Flutter SDK to PATH)" >&2
  exit 1
fi

BUN_BIN="${BUN:-$(command -v bun || true)}"
if [[ -z "$BUN_BIN" && -x "$HOME/.bun/bin/bun" ]]; then
  BUN_BIN="$HOME/.bun/bin/bun"
fi
if [[ -z "$BUN_BIN" || ! -x "$BUN_BIN" ]]; then
  echo "error: bun executable not found (install Bun or add it to PATH)" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

echo "Building h2f-reader ($BUN_BIN)..."
(
  cd "$REPO_ROOT/reader"
  "$BUN_BIN" install --frozen-lockfile
  "$BUN_BIN" build --compile src/cli.ts --outfile "$OUT_DIR/h2f-reader"
)

echo "Building h2f ($DART_BIN)..."
(
  cd "$REPO_ROOT/emitter"
  "$DART_BIN" pub get --enforce-lockfile
  "$DART_BIN" compile exe bin/h2f.dart -o "$OUT_DIR/h2f"
)

chmod +x "$OUT_DIR/h2f" "$OUT_DIR/h2f-reader"

VERSION_OUT="$("$OUT_DIR/h2f" --version)"
echo "Built $VERSION_OUT:"
ls -lh "$OUT_DIR/h2f" "$OUT_DIR/h2f-reader"

if [[ -n "$INSTALL_PREFIX" ]]; then
  mkdir -p "$INSTALL_PREFIX"
  INSTALL_PREFIX="$(cd "$INSTALL_PREFIX" && pwd)"
  LIBEXEC_DIR="$INSTALL_PREFIX/libexec/h2f"
  BIN_DIR="$INSTALL_PREFIX/bin"
  mkdir -p "$LIBEXEC_DIR" "$BIN_DIR"
  cp "$OUT_DIR/h2f" "$OUT_DIR/h2f-reader" "$LIBEXEC_DIR/"
  chmod +x "$LIBEXEC_DIR/h2f" "$LIBEXEC_DIR/h2f-reader"
  ln -sf "$LIBEXEC_DIR/h2f" "$BIN_DIR/h2f"
  echo "Installed: $BIN_DIR/h2f -> $LIBEXEC_DIR/h2f"
fi

if [[ -n "$ARCHIVE_PATH" ]]; then
  mkdir -p "$(dirname "$ARCHIVE_PATH")"
  tar -czf "$ARCHIVE_PATH" -C "$OUT_DIR" h2f h2f-reader
  echo "Archived: $ARCHIVE_PATH ($(du -h "$ARCHIVE_PATH" | cut -f1))"
fi
