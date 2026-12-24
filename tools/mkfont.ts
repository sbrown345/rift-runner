// Draws Rift Runner's lettering: chamfered, slanted strokes with a rift cut
// across the big size. Run: bun tools/mkfont.ts
import { deflateSync } from "node:zlib";
import { mkdirSync, writeFileSync } from "node:fs";

// Stroke centre lines on a grid 4 wide and 6 high, y down. A path that ends
// where it began is closed.
const GLYPHS: Record<string, string> = {
  A: "0,6 0,2 2,0 4,2 4,6|0,4 4,4",
  B: "0,0 3,0 4,1 4,2 3,3 4,4 4,5 3,6 0,6 0,0|0,3 3,3",
  C: "4,0 1,0 0,1 0,5 1,6 4,6",
  D: "0,0 2.5,0 4,1.5 4,4.5 2.5,6 0,6 0,0",
  E: "4,0 0,0 0,6 4,6|0,3 3,3",
  F: "4,0 0,0 0,6|0,3 3,3",
  G: "4,0 1,0 0,1 0,5 1,6 4,6 4,3 2.2,3",
  H: "0,0 0,6|4,0 4,6|0,3 4,3",
  I: "0,0 0,6",
  J: "4,0 4,5 3,6 1,6 0,5 0,4",
  K: "0,0 0,6|4,0 1,3 4,6|0,3 1,3",
  L: "0,0 0,6 4,6",
  M: "0,6 0,0 2.5,3 5,0 5,6",
  N: "0,6 0,0 4,6 4,0",
  O: "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0",
  P: "0,6 0,0 3,0 4,1 4,2.6 3,3.6 0,3.6",
  Q: "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0|2.4,4.4 4.2,6.2",
  R: "0,6 0,0 3,0 4,1 4,2.4 3,3.4 0,3.4|2,3.4 4,6",
  S: "4,0 1,0 0,1 0,2 1,3 3,3 4,4 4,5 3,6 0,6",
  T: "0,0 4,0|2,0 2,6",
  U: "0,0 0,5 1,6 3,6 4,5 4,0",
  V: "0,0 0,2.5 2,6 4,2.5 4,0",
  W: "0,0 0,6 2.5,3 5,6 5,0",
  X: "0,0 4,6|4,0 0,6",
  Y: "0,0 2,3 4,0|2,3 2,6",
  Z: "0,0 4,0 0,6 4,6",
  "0": "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0",
  "1": "0.6,1 1.6,0 1.6,6",
  "2": "0,0 3,0 4,1 4,2 0,6 4,6",
  "3": "0,0 3,0 4,1 4,2 3,3 4,4 4,5 3,6 0,6|1,3 3,3",
  "4": "3,6 3,0 0,4 4,4",
  "5": "4,0 0,0 0,2.6 3,2.6 4,3.6 4,5 3,6 0,6",
  "6": "3.6,0 1,0 0,1 0,5 1,6 3,6 4,5 4,3.7 3,2.7 0,2.7",
  "7": "0,0 4,0 1.4,6",
  "8": "1,0 3,0 4,1 4,2 3,3 4,4 4,5 3,6 1,6 0,5 0,4 1,3 0,2 0,1 1,0|1,3 3,3",
  "9": "0.4,6 3,6 4,5 4,1 3,0 1,0 0,1 0,2.3 1,3.3 4,3.3",
  ":": "0,1.4 0,2.3|0,4.1 0,5",
};

type Pt = [number, number];
type Size = { cap: number; width: number; stroke: number; gap: number; rift?: number };
const SIZES: Record<string, Size> = {
  big: { cap: 40, width: 21, stroke: 7, gap: 5.5, rift: 2.5 },
  mid: { cap: 28, width: 14.5, stroke: 4.8, gap: 5 },
  small: { cap: 20, width: 10.5, stroke: 3.2, gap: 4.4 },
};
const SLANT = 0.16;
const SS = 8;

/** One convex quad per stroke segment, mitred where strokes join. A sharp join
 *  overlaps its two strokes instead, and the glyph's box trims the ends. */
function quads(path: Pt[], half: number): Pt[][] {
  const closed = path.length > 2 && path[0]![0] === path.at(-1)![0] && path[0]![1] === path.at(-1)![1];
  const p = closed ? path.slice(0, -1) : path;
  const n = p.length;
  const normal = (a: Pt, b: Pt): Pt => {
    const l = Math.hypot(b[0] - a[0], b[1] - a[1]);
    return [-(b[1] - a[1]) / l, (b[0] - a[0]) / l];
  };
  /** Where the segment leaving (dir 1) or reaching (dir -1) point i has its two corners. */
  const corners = (i: number, dir: 1 | -1): [Pt, Pt] => {
    const at = p[i]!, other = p[(i + dir + n) % n]!;
    const own = dir === 1 ? normal(at, other) : normal(other, at);
    const joined = closed || (dir === 1 ? i > 0 : i < n - 1);
    let x = own[0] * half, y = own[1] * half, ex = 0, ey = 0;
    if (joined) {
      const far = p[(i - dir + n) % n]!;
      const next = dir === 1 ? normal(far, at) : normal(at, far);
      const dot = own[0] * next[0] + own[1] * next[1];
      if (dot > -0.3) {
        const k = half / (1 + dot);
        x = (own[0] + next[0]) * k; y = (own[1] + next[1]) * k;
      } else {
        const l = Math.hypot(other[0] - at[0], other[1] - at[1]);
        ex = ((at[0] - other[0]) / l) * half; ey = ((at[1] - other[1]) / l) * half;
      }
    }
    return [[at[0] + ex + x, at[1] + ey + y], [at[0] + ex - x, at[1] + ey - y]];
  };
  const out: Pt[][] = [];
  for (let i = 0; i < (closed ? n : n - 1); i++) {
    const [a, b] = corners(i, 1), [c, d] = corners((i + 1) % n, -1);
    out.push([a, c, d, b]);
  }
  return out;
}

function inside(q: Pt[], x: number, y: number): boolean {
  let hit = false;
  for (let i = 0, j = q.length - 1; i < q.length; j = i++) {
    const [ax, ay] = q[i]!, [bx, by] = q[j]!;
    if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax) hit = !hit;
  }
  return hit;
}

function draw(spec: string, s: Size) {
  const inner = s.cap - s.stroke;
  const paths = spec.split("|").map((path) => path.split(" ").map((xy): Pt => {
    const [x, y] = xy.split(",").map(Number) as Pt;
    return [(x / 4) * s.width, (y / 6) * inner + s.stroke / 2];
  }));
  const qs = paths.flatMap((p) => quads(p, s.stroke / 2));
  const right = Math.max(...paths.flat().map((p) => p[0]));
  const lean = Math.ceil(s.cap * SLANT);
  const w = Math.ceil(right + s.stroke) + lean + 2, h = s.cap;
  const px = new Uint8Array(w * h);
  const cut = h * 0.6;
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    let n = 0;
    for (let k = 0; k < SS * SS; k++) {
      const sy = y + (Math.floor(k / SS) + 0.5) / SS;
      let sx = x + ((k % SS) + 0.5) / SS - s.stroke / 2 - (h - sy) * SLANT;
      if (s.rift) {
        const line = cut - (sx - right / 2) * 0.12;
        if (Math.abs(sy - line) < s.rift / 2) continue;
        if (sy < line) sx -= 1;
      }
      if (qs.some((q) => inside(q, sx, sy))) n++;
    }
    px[y * w + x] = Math.round((n * 255) / (SS * SS));
  }
  return { w, h, px, advance: Math.round(right + s.stroke + s.gap) };
}

function png(w: number, h: number, grey: Uint8Array): Buffer {
  const chunk = (type: string, data: Buffer) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(Bun.hash.crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4);
  head[8] = 8;
  const raw = Buffer.alloc((w + 1) * h);
  for (let y = 0; y < h; y++) raw.set(grey.subarray(y * w, (y + 1) * w), y * (w + 1) + 1);
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", head), chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

const dir = `${import.meta.dir}/../resources/fonts`;
mkdirSync(dir, { recursive: true });
for (const [name, s] of Object.entries(SIZES)) {
  const glyphs = Object.entries(GLYPHS).map(([ch, spec]) => ({ ch, ...draw(spec, s) }));
  const W = 512;
  let x = 0, y = 0;
  const at = glyphs.map((g) => {
    if (x + g.w > W) { x = 0; y += s.cap + 1; }
    const p = { x, y };
    x += g.w + 1;
    return p;
  });
  const H = y + s.cap;
  const page = new Uint8Array(W * H);
  glyphs.forEach((g, i) => {
    for (let r = 0; r < g.h; r++) page.set(g.px.subarray(r * g.w, (r + 1) * g.w), (at[i]!.y + r) * W + at[i]!.x);
  });
  const space = Math.round(s.width * 0.75);
  const line = s.cap + 2;
  writeFileSync(`${dir}/${name}.png`, png(W, H, page));
  writeFileSync(`${dir}/${name}.fnt`, [
    `info face="Rift" size=${s.cap} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing=1,1`,
    `common lineHeight=${line} base=${s.cap + 1} scaleW=${W} scaleH=${H} pages=1 packed=0`,
    `page id=0 file="${name}.png"`,
    `chars count=${glyphs.length + 1}`,
    `char id=32 x=0 y=0 width=0 height=0 xoffset=0 yoffset=0 xadvance=${space} page=0 chnl=15`,
    ...glyphs.map((g, i) => `char id=${g.ch.charCodeAt(0)} x=${at[i]!.x} y=${at[i]!.y} width=${g.w} height=${g.h} xoffset=0 yoffset=1 xadvance=${g.advance} page=0 chnl=15`),
    "",
  ].join("\n"));
}
