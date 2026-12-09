import { existsSync } from "node:fs";
import { basename, join } from "node:path";
import { hookAttrs, tagAttrs } from "./bench.ts";
import { definedFamilies, loadFaces } from "./fontmap.ts";
import { BOARD_ID, cssWithStandIns, FONT_PREFIX, fontFaceCss } from "./harness.ts";

/** Static catalog host: the same mapped fonts, reset and board as catalogPage.
 * Empty host chrome is authored from its fixed dimensions; no chrome templates are expanded. */
export function catalogDocumentFactory(v2: string) {
  const faces = loadFaces();
  const names = definedFamilies(faces);
  for (const face of faces) {
    if (!existsSync(join(v2, "fonts/bench", basename(face.file)))) throw new Error("missing catalog font " + basename(face.file));
  }
  const fonts = fontFaceCss(faces).replaceAll(FONT_PREFIX, "../../fonts/bench/");
  const css = "html,body{margin:0;padding:0;background:transparent;overflow:hidden;font-family:'SF Pro',system-ui,sans-serif}*{box-sizing:border-box;scrollbar-width:none}*::-webkit-scrollbar{display:none}";
  return (raw: string) => {
    let hooks = 0;
    const body = cssWithStandIns(raw, names).replace(/<(status-bar|home-indicator|icon|tab-bar)\b[^>]*\/?> *(?:<\/\1>)?/gi, (whole, tag: string) => {
      const attrs = tagAttrs(whole.trimEnd());
      const size = parseFloat(attrs.size ?? "") || 20;
      const style: Record<string,string> = {
        "status-bar": "display:block;position:relative;height:62px;flex-shrink:0",
        "home-indicator": "display:block;position:absolute;left:128px;bottom:8px;width:134px;height:5px",
        "icon": `display:inline-block;width:${size}px;height:${size}px;flex-shrink:0`,
        // The bare catalog host has no app tabs. Keep the original tag in the document.
        "tab-bar": "display:none",
      };
      const given = Object.entries(attrs).filter(([k]) => k !== "style").map(([k,v]) => ` ${k}="${Bun.escapeHTML(v)}"`).join("");
      hooks++;
      return `<${tag}${given}${hookAttrs({tag, attrs})} style="${style[tag]}"></${tag}>${whole.slice(whole.trimEnd().length)}`;
    });
    return { hooks, html: `<!doctype html><html><head><meta charset="utf-8"><style>${fonts}\n${css}</style></head><body><div id="${BOARD_ID}" style="width:390px;height:844px;display:flex;flex-direction:column;position:relative;overflow:clip">${body}</div></body></html>` };
  };
}
