import { expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

test("inline picture bytes, natural sizes, and references survive CSS ranges and HTML attributes", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-inline-pics-"));
  try {
    const pics = join(dir, "pics"), file = join(dir, "p.html");
    const gif = "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 4" width="8"><title>é+%</title></svg>';
    const id = (bytes: Buffer) => "h2f-" + createHash("sha1").update(bytes).digest("hex").slice(0, 16);
    const g = id(Buffer.from(gif, "base64")), v = id(Buffer.from(svg));
    writeFileSync(file, `<!doctype html><style>
      div {animation: badge 1s}
      @keyframes badge { to { background-image: url(data:image/gif;base64,${gif}) } }
      @media(min-width:600px) {div {background-image:url("data:image/svg+xml,${encodeURIComponent(svg)}")}}
      </style><div></div><img src="DATA:image/gif;base64,${gif.replaceAll("/", "%2F")}">
      <video poster="data:image/gif;base64,${gif}"></video><img src="data:image/png;base64,broken!">`);
    const { page, messages } = readPage(file, { viewport: { width: 390, height: 220 }, widths: [390, 800], states: false, picsDir: pics });
    const body = page.root.children.find((el: any) => el.tag === "body");
    const [box, img, poster, bad] = body.children.filter((el: any) => el.tag);
    expect(img.attrs.src).toBe("picture:" + g);
    expect(img.natural).toEqual({ width: 1, height: 1, ratio: 1 });
    expect(poster.attrs.poster).toBe(img.attrs.src);
    expect(poster.natural).toEqual(img.natural);
    expect(page.keyframes.badge[0].style["background-image"]).toBe('url("picture:' + g + '")');
    expect(box.ranges[0].style["background-image"]).toBe('url("picture:' + v + '")');
    expect(page.pictures[v]).toEqual({ width: 8, height: null, ratio: 2 });
    expect(bad.attrs.src).toBeUndefined();
    expect(messages.list.some((m: any) => JSON.stringify(m).includes("not read as a picture"))).toBe(true);
    expect(readdirSync(pics).sort()).toEqual([g + ".gif", v + ".svg"].sort());
    expect(readFileSync(join(pics, v + ".svg"), "utf8")).toBe(svg);
    expect(readFileSync(join(pics, g + ".gif"))).toEqual(Buffer.from(gif, "base64"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test.skipIf(process.platform !== "darwin")("an embedded BMP is published as PNG under the original bytes' ID", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-bmp-"));
  try {
    const bmp = Buffer.alloc(58);
    bmp.write("BM");
    bmp.writeUInt32LE(bmp.length, 2);
    bmp.writeUInt32LE(54, 10);
    bmp.writeUInt32LE(40, 14);
    bmp.writeUInt32LE(1, 18);
    bmp.writeUInt32LE(1, 22);
    bmp.writeUInt16LE(1, 26);
    bmp.writeUInt16LE(24, 28);
    bmp[56] = 255;
    const src = join(dir, "p.html"), pics = join(dir, "pics");
    writeFileSync(src, `<!doctype html><img src="data:image/bmp;base64,${bmp.toString("base64")}">`);
    const { page } = readPage(src, { viewport: { width: 390, height: 220 }, picsDir: pics, states: false });
    const id = "h2f-" + createHash("sha1").update(bmp).digest("hex").slice(0, 16);
    expect(page.pictures[id]).toEqual({ width: 1, height: 1, ratio: 1 });
    expect(readFileSync(join(pics, id + ".png")).subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("pictures choose the first applicable source and expose density-corrected natural dimensions", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-srcset-"));
  try {
    const file = join(dir, "p.html");
    const raster = (size: number) => {
      const gif = Buffer.from("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7", "base64");
      gif.writeUInt16LE(size, 6); gif.writeUInt16LE(size, 8);
      return "data:image/gif;base64," + gif.toString("base64");
    };
    writeFileSync(file, `<picture><source type="image/invalid" srcset="${raster(2)}">
      <source media="(min-width:700px)" sizes="50vw" srcset="${raster(800)} 800w">
      <img srcset="${raster(960)} 960w" sizes="(min-width:700px) 200px, 100vw"></picture>
      <img src="${raster(8)}" srcset="${raster(12)} 2x">`);
    const { page } = readPage(file, { viewport: { width: 390, height: 220 }, widths: [390, 800], states: false });
    const body = page.root.children.find((e: any) => e.tag === "body");
    const img = body.children[0].children.find((e: any) => e.tag === "img");
    expect(img.natural.width).toBe(389);
    expect(img.ranges[0].natural.width).toBe(400);
    expect(body.children.find((e: any) => e.tag === "img").natural.width).toBe(8);
    expect(page.pictures[img.attrs.src.slice(8)].width).toBe(960);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
