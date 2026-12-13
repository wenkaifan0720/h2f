import { expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PNG } from "pngjs";
import { REGION_FAIL_PX, pageInfo, scoreWidth } from "./score.ts";

test("two pixels: masked_mae outside the shared reference mask is reported; the full-frame mean decides", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-mean-"));
  const put = (file: string, data: string | Buffer) => writeFileSync(join(dir, file), data);
  const boxes = (side: string, x: number, width: number) => put(`boxes.${side}.2.json`, JSON.stringify({ boxes: { e0: [0,0,2,1], e1: [x,0,width,1] } }));
  const shot = (side: string, values: number[]) => {
    const png = new PNG({ width: values.length, height: 1 });
    values.forEach((v, i) => png.data.set([v, v, v, 255], 4 * i));
    put(`shot.${side}.2.png`, PNG.sync.write(png));
  };
  try {
    put("page.json", JSON.stringify({ root: { id: "e0", tag: "div", children: [{ id: "e1", tag: "div", hook: { tag: "icon" } }] } }));
    const score = () => scoreWidth(dir, 2, 2, false, pageInfo(dir)).score;
    boxes("chrome", 0, 1);
    boxes("flutter", 0, 1);
    shot("chrome", [0, 0]);
    expect(score()).toMatchObject({ pass: false, shot_status: "missing" });
    shot("flutter", [255, 2]);
    expect(score()).toMatchObject({ mae: 128.5, masked_mae: 2, excluded_px: 1, pass: false });
    shot("flutter", [255, 1]);
    // the masked mean passes, but Flutter drew in the placeholder: the full frame fails
    expect(score()).toMatchObject({ mae: 128, masked_mae: 1, pass: false });
    boxes("flutter", 1, 1);
    // Moving the candidate hook cannot mask a second pixel.
    expect(score()).toMatchObject({ masked_mae: 1, excluded_px: 1, pass: false });
    boxes("chrome", 0, 2);
    expect(score()).toMatchObject({ masked_mae: null, excluded_px: 2, shot_status: "fully_masked", pass: false });
    // the full frame under 2: passes, masked or not
    shot("flutter", [1, 2]);
    expect(score()).toMatchObject({ mae: 1.5, masked_mae: null, shot_status: "fully_masked", pass: true });
    boxes("chrome", 0, 1);
    expect(score()).toMatchObject({ mae: 1.5, masked_mae: 2, pass: true });
    shot("flutter", [0]);
    expect(score()).toMatchObject({ masked_mae: null, shot_status: "size_mismatch", pass: false });
  } finally {
    rmSync(dir, { recursive: true });
  }
});

test("a frame passes on the unrounded full-frame mean under 2", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-full-"));
  const put = (file: string, data: string | Buffer) => writeFileSync(join(dir, file), data);
  const shot = (side: string, values: number[]) => {
    const png = new PNG({ width: values.length, height: 1 });
    values.forEach((v, i) => png.data.set([v, v, v, 255], 4 * i));
    put(`shot.${side}.4.png`, PNG.sync.write(png));
  };
  try {
    put("page.json", JSON.stringify({ root: { id: "e0", tag: "div", children: [] } }));
    for (const side of ["chrome", "flutter"]) put(`boxes.${side}.4.json`, JSON.stringify({ boxes: { e0: [0, 0, 4, 1] } }));
    const score = () => scoreWidth(dir, 4, 2, false, pageInfo(dir)).score;
    shot("chrome", [0, 0, 0, 0]);
    shot("flutter", [2, 2, 2, 1]);
    expect(score()).toMatchObject({ mae: 1.75, excluded_px: 0, pass: true });
    shot("flutter", [2, 2, 2, 2]);
    expect(score()).toMatchObject({ mae: 2, pass: false });
    // exactly 2 is not under 2
    shot("flutter", [8, 0, 0, 0]);
    expect(score()).toMatchObject({ mae: 2, pass: false });
    shot("flutter", [7, 0, 0, 0]);
    expect(score()).toMatchObject({ mae: 1.75, pass: true });
  } finally {
    rmSync(dir, { recursive: true });
  }
});

test("a 10x10 wrong patch fails although the full-frame mean is under 2; text-edge speckle passes", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-region-"));
  const put = (file: string, data: string | Buffer) => writeFileSync(join(dir, file), data);
  const W = 200, H = 100;
  const shot = (side: string, paint: (png: PNG) => void) => {
    const png = new PNG({ width: W, height: H });
    png.data.fill(255);
    paint(png);
    put(`shot.${side}.${W}.png`, PNG.sync.write(png));
  };
  const px = (png: PNG, x: number, y: number, v: number) => png.data.set([v, v, v, 255], 4 * (y * W + x));
  // three "glyph" stems, drawn one pixel further right on the Flutter side (anti-aliasing's shift, forgiven)
  const glyphs = (png: PNG, dx: number) => { for (const x0 of [20, 60]) for (let y = 30; y < 50; y++) for (let x = x0; x < x0 + 3; x++) px(png, x + dx, y, 0); };
  try {
    put("page.json", JSON.stringify({ root: { id: "e0", tag: "div", children: [] } }));
    for (const side of ["chrome", "flutter"]) put(`boxes.${side}.${W}.json`, JSON.stringify({ boxes: { e0: [0, 0, W, H] } }));
    const score = () => scoreWidth(dir, W, 2, false, pageInfo(dir)).score as any;
    shot("chrome", (p) => glyphs(p, 0));
    // speckle: lone grey pixels beside the glyphs, each its own group (under A), and the stems shifted by one
    shot("flutter", (p) => { glyphs(p, 1); for (let k = 0; k < 40; k++) px(p, 5 + 4 * k, 10 + (k % 3) * 40, 120); });
    let s = score();
    expect(s.mae).toBeLessThan(2);
    expect(s.largest_region_px).toBeLessThan(REGION_FAIL_PX);
    expect(s).toMatchObject({ pass_mean: true, pass: true });
    // a 10x10 patch the other side lacks: 100 px off, mean 255 * 100 / 20000 = 1.275
    shot("flutter", (p) => { glyphs(p, 0); for (let y = 70; y < 80; y++) for (let x = 150; x < 160; x++) px(p, x, y, 0); });
    s = score();
    expect(s.mae).toBeLessThan(2);
    expect(s.largest_region_px).toBe(100);
    expect(s).toMatchObject({ pass_mean: true, pass: false });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("non-cascading metrics isolate root failures from carried parent/sibling shifts", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-noncascade-"));
  const put = (file: string, data: string) => writeFileSync(join(dir, file), data);
  try {
    put("page.json", JSON.stringify({
      root: {
        id: "e0",
        tag: "div",
        style: { display: "block" },
        children: [
          { id: "e1", tag: "div", style: { display: "block" }, children: [{ text: "Header" }] },
          {
            id: "e2",
            tag: "div",
            style: { display: "block" },
            children: [
              { id: "e3", tag: "p", style: { display: "block" }, children: [{ text: "Body" }] },
            ],
          },
          { id: "e4", tag: "div", style: { display: "block" }, children: [{ text: "Footer" }] },
        ],
      },
    }));
    // e1 is +5px taller on Flutter; e2, e3, e4 all have exact own sizes and relative positions,
    // shifted down +5px purely by e1 (e0 also grows +5px).
    put("boxes.chrome.390.json", JSON.stringify({
      boxes: {
        e0: [0, 0, 390, 100],
        e1: [0, 0, 390, 20],
        e2: [0, 20, 390, 40],
        e3: [10, 30, 370, 20],
        e4: [0, 60, 390, 40],
      },
    }));
    put("boxes.flutter.390.json", JSON.stringify({
      boxes: {
        e0: [0, 0, 390, 105],
        e1: [0, 0, 390, 25],
        e2: [0, 25, 390, 40],
        e3: [10, 35, 370, 20],
        e4: [0, 65, 390, 40],
      },
    }));
    const s = scoreWidth(dir, 390, 2, false, pageInfo(dir)).score;
    expect(s.status).toBe("scored");
    if (s.status === "scored") {
      expect(s.ok).toBe(0);
      expect(s.edges_ok).toBe(0);
      // e2 & e4 are carried: sibling, e3 is carried: parent; only e0 (root/frame) and e1 (text height) are root fails.
      expect(s.carried_fails).toBe(3);
      expect(s.root_fails).toBe(2);
      expect(s.size_ok_count).toBe(3);
      expect(s.size_ok).toBe(0.6);
      expect(s.own_edges_ok).toBe(0.6);
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
