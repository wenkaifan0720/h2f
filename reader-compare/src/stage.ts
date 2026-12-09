import { copyFileSync, existsSync, mkdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { basename, dirname, extname, join, relative, resolve, sep } from "node:path";

export type Source = { id: string; html: string; root?: string; assets?: string[]; pictures?: string };
const asset = /\.(?:css|png|jpe?g|gif|webp|svg|avif|bmp|ico|woff2?|otf|ttf|ttc)$/i;
const refuse =
  /(?:^|\/)(?:\.[^/]+|(?:page|oracle|boxes(?:\.[^/]+)?)\.json|(?:shot|boxes)\.(?:chrome|flutter)\.[^/]+)(?:\/|$)/i;
export function inside(root: string, file: string) {
  const rel = relative(root, file);
  return rel === "" || (rel !== ".." && !rel.startsWith(".." + sep) && !rel.startsWith(sep));
}

function cssRefs(css: string): string[] {
  const refs: string[] = [];
  // Skip comments and literal strings, e.g. content: "url(example.png)".
  const pattern =
    /\/\*[\s\S]*?\*\/|@import\s+(?:"([^"]+)"|'([^']+)')|url\(\s*(?:"([^"]*)"|'([^']*)'|([^'")]*?))\s*\)|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/gi;
  for (const m of css.matchAll(pattern)) {
    const ref = m.slice(1).find((v) => v !== undefined);
    if (ref) refs.push(ref);
  }
  return refs;
}

function htmlRefs(html: string) {
  const refs: string[] = [];
  let base = "",
    sheet = "";
  new HTMLRewriter()
    .on("*", {
      element(el) {
        const attr = (name: string) => el.getAttribute(name) ?? "";
        const tag = el.tagName;
        if (tag === "base" && !base) base = attr("href");
        if (tag === "link" && /\b(?:stylesheet|icon|preload)\b/i.test(attr("rel")) && attr("as") !== "script")
          refs.push(attr("href"));
        if (tag === "img" || tag === "source" || (tag === "input" && attr("type") === "image")) {
          refs.push(attr("src"));
          for (const m of attr("srcset").matchAll(/(?:^|,\s*)(data:[^\s]+|[^\s,]+)(?:\s+[^,]+)?/g)) refs.push(m[1]);
        }
        if (tag === "video") refs.push(attr("poster"));
        if (tag === "image" || tag === "use") refs.push(attr("href"), attr("xlink:href"));
        refs.push(...cssRefs(attr("style")));
      },
    })
    .on("style", {
      text(t) {
        sheet += t.text;
      },
      element(el) {
        el.onEndTag(() => {
          refs.push(...cssRefs(sheet));
          sheet = "";
        });
      },
    })
    .transform(html);
  return { refs, base };
}

/** Copy only this document and its local dependencies. Never enumerate sibling source pages. */
export function stageSource(source: Source, dest: string) {
  const html = realpathSync(source.html);
  const root = realpathSync(source.root ?? dirname(html));
  if (!inside(root, html) || !/\.html?$/i.test(html))
    throw Error("source must be an HTML file under its root: " + html);
  const visited = new Set<string>();
  function copy(file: string, rel: string) {
    if (refuse.test(rel) || !inside(dest, resolve(dest, rel))) throw Error("invalid staged path " + rel);
    const target = join(dest, rel);
    if (visited.has(target)) return false;
    visited.add(target);
    if (!statSync(file).isFile()) throw Error("expected a regular asset: " + file);
    mkdirSync(dirname(target), { recursive: true });
    copyFileSync(file, target);
    return true;
  }
  function picture(ref: string) {
    const store = source.pictures ?? join(root, "pics");
    if (!existsSync(store)) throw Error("set the source manifest pictures directory for " + ref);
    const id = /^picture:([\w-]+)$/.exec(ref)?.[1];
    if (!id) throw Error("invalid picture id " + ref);
    const dir = realpathSync(store);
    const file = ["png", "jpg", "gif", "webp", "svg"].map((ext) => join(dir, id + "." + ext)).find(existsSync);
    if (!file) throw Error("missing " + ref + " in " + dir);
    const real = realpathSync(file);
    if (!inside(dir, real) || !asset.test(real) || refuse.test(relative(dir, real)))
      throw Error("invalid picture path " + file);
    copy(real, join("pics", basename(file)));
  }
  function add(file: string) {
    if (!inside(root, file) || !asset.test(file) || refuse.test(relative(root, file)))
      throw Error("unsupported local asset " + file);
    const real = realpathSync(file);
    if (!inside(root, real) || !asset.test(real) || refuse.test(relative(root, real)))
      throw Error("invalid asset target " + file);
    if (copy(real, relative(root, file)) && extname(file).toLowerCase() === ".css")
      for (const ref of cssRefs(readFileSync(real, "utf8"))) follow(ref, file);
  }
  function follow(ref: string, from: string) {
    if (ref.startsWith("picture:")) {
      picture(ref);
      return;
    }
    if (!ref || ref.startsWith("#") || /^(?:[a-z][\w+.-]*:|\/\/)/i.test(ref)) return;
    const path = decodeURIComponent(ref.split(/[?#]/, 1)[0]);
    if (path) add(path.startsWith("/") ? resolve(root, "." + path) : resolve(dirname(from), path));
  }
  const rel = relative(root, html);
  copy(html, rel);
  const { refs, base } = htmlRefs(readFileSync(html, "utf8"));
  // A dummy same-origin URL resolves <base>, document-relative and site-root references identically.
  const document = new URL(rel.split(sep).map(encodeURIComponent).join("/"), "https://input.invalid/");
  const urlBase = new URL(base || document.href, document);
  for (const ref of refs) {
    if (!ref || ref.startsWith("#")) continue;
    if (ref.startsWith("picture:")) {
      picture(ref);
      continue;
    }
    const url = new URL(ref, urlBase);
    if (url.origin === document.origin) follow(url.pathname, html);
  }
  for (const extra of source.assets ?? []) add(resolve(root, extra));
  return { root, html: join(dest, rel) };
}
