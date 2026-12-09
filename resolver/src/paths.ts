// Where the resolver reads its inputs. All read only.
import { existsSync } from "node:fs";
import { join } from "node:path";

export const CORPUS = process.env.H2F_CORPUS ?? "";
export const CATALOG = join(CORPUS, "packages/design_catalog/catalog");
export const CATALOG_FONTS = join(CORPUS, "packages/design_catalog/fonts");
export const NATIVE_FONTS = join(CORPUS, "packages/native/assets/fonts");
/** drip's media corpus: where a `picture:<id>` the catalog's pics/ has not got lives (drip's pictureFile order). */
export const MEDIA_CORPUS = process.env.H2F_MEDIA_CORPUS ?? "";
export const FIXTURES = process.env.H2F_FIXTURES ?? "";
export const CHROME =
  process.env.H2F_CHROME ??
  join(process.env.HOME ?? "", "Library/Caches/ms-playwright/chromium_headless_shell-1248/chrome-headless-shell-mac-arm64/chrome-headless-shell");
export const RESOLVER_DIR = join(import.meta.dir, "..");

/** A picture's file, as drip's design_catalog pictureFile finds it: the catalog's pics/, then the media corpus. */
export function pictureFile(id: string): string | null {
  if (!/^[0-9a-zA-Z_-]+$/.test(id)) return null;
  for (const path of [join(CATALOG, "pics", `${id}.jpg`), join(MEDIA_CORPUS, "images", `${id}.jpg`), join(MEDIA_CORPUS, "logos/png", `${id}.png`)]) {
    if (existsSync(path)) return path;
  }
  return null;
}
