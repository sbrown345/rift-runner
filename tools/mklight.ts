// Works out the colours a run flies through, dusk to night to dawn to day and
// round again, as one JSON resource per step. Run: bun tools/mklight.ts
import { mkdirSync, writeFileSync } from "node:fs";

type Look = {
  /** dark, mid and light of floor A, floor B, rock and high caps */
  ramps: number[];
  haze: number;
  /** six bands from the horizon up, then the top of the sky */
  sky: number[];
  mountains: number;
  stars: boolean;
  /** sun's height over the horizon, half the canyon's width, its walls' height */
  sun: number; width: number; walls: number;
};

const LOOKS: Look[] = [
  { // dusk
    ramps: [0x0c1030, 0x1a2456, 0x2c3e80, 0x141a46, 0x26347a, 0x3e56a8,
      0x0a0e26, 0x1f4e7a, 0x5cd4de, 0x3a2a6a, 0x8c74c0, 0xf4dcff],
    haze: 0xb8507c, sky: [0xffb36b, 0xff7a59, 0xe0507a, 0xa03a8c, 0x5e2a84, 0x2e1760, 0x120a34],
    mountains: 0x6e2c7c, stars: true, sun: 34, width: 190, walls: 800,
  },
  { // night
    ramps: [0x060a1c, 0x0e1a3a, 0x1c3560, 0x0a1026, 0x14244c, 0x264878,
      0x080c20, 0x1c2f5c, 0x5a86c8, 0x30406c, 0x88a0d0, 0xf0f8ff],
    haze: 0x1e4a78, sky: [0x3fa0b0, 0x2a7a9c, 0x1e5684, 0x163a68, 0x10264c, 0x0b1836, 0x070e24],
    mountains: 0x16305c, stars: true, sun: -76, width: 230, walls: 480,
  },
  { // dawn
    ramps: [0x2a1c38, 0x4c3450, 0x7c5468, 0x34223f, 0x5c4060, 0x8e6478,
      0x2a1830, 0x7a4a5c, 0xf0b080, 0x6a4460, 0xc89888, 0xfff0d0],
    haze: 0xe09a70, sky: [0xffe9a8, 0xffc88a, 0xf0a08a, 0xc07c98, 0x80609c, 0x4a4888, 0x2e3470],
    mountains: 0x9a5c80, stars: true, sun: 20, width: 180, walls: 1150,
  },
  { // day
    ramps: [0x5a5440, 0x7e7658, 0xa89c74, 0x645e48, 0x8a8260, 0xb8ac82,
      0x3c3a30, 0x8c8460, 0xe8dca0, 0x706848, 0xc8bc88, 0xfffbe0],
    haze: 0xa8d0e0, sky: [0xe0f4f8, 0xb4e0f0, 0x84c4e8, 0x58a4dc, 0x3a84c8, 0x2a68b0, 0x1e5098],
    mountains: 0x6890b8, stars: false, sun: 44, width: 205, walls: 900,
  },
];
const STEPS = 3;
/** spire front, light and dark side; crystal light, mid and dark; boost pad and its arrow */
const OBJECTS = [0xe8305a, 0xff8a70, 0x7a1038, 0xecfff6, 0x5cffb0, 0x18b078, 0x1090b0, 0xb8f8ff];

/** Blend two 0xRRGGBB colours, t in 0..256. */
function mix(a: number, b: number, t: number): number {
  const channel = (s: number) => {
    const x = (a >> s) & 255, y = (b >> s) & 255;
    return (x + (((y - x) * t) >> 8)) << s;
  };
  return channel(16) | channel(8) | channel(0);
}

const dir = `${import.meta.dir}/../resources/light`;
mkdirSync(dir, { recursive: true });
const ids: string[] = [];
for (let n = 0; n < LOOKS.length * STEPS; n++) {
  const a = LOOKS[Math.floor(n / STEPS)]!, b = LOOKS[(Math.floor(n / STEPS) + 1) % LOOKS.length]!;
  const t = ((n % STEPS) * 256) / STEPS;
  const between = (x: number, y: number) => Math.round(x + ((y - x) * t) / 256);
  const ramps = a.ramps.map((c, i) => mix(c, b.ramps[i]!, t));
  const haze = mix(a.haze, b.haze, t);
  const land: number[] = [], objects: number[] = [];
  // Fog thickens faster than distance. Level 31 is exactly the haze, so the
  // far edge of the mesh never shows.
  for (let f = 0; f < 32; f++) {
    const amt = Math.floor((f * f * 256) / 961), oamt = Math.floor((f * f * f * 256) / 29791);
    for (let m = 0; m < 4; m++) for (let s = 0; s < 8; s++) {
      const [dark, mid, light] = ramps.slice(m * 3) as [number, number, number];
      land.push(mix(s < 4 ? mix(dark, mid, s * 64) : mix(mid, light, (s - 4) * 85), haze, amt));
    }
    for (const c of OBJECTS) objects.push(mix(c, haze, oamt));
  }
  const starry = (t < 128 ? a : b).stars;
  const scene = [
    ...a.sky.map((c, i) => mix(c, b.sky[i]!, t)), mix(a.mountains, b.mountains, t), haze, starry ? 0xfff4e0 : 0,
    between(a.sun, b.sun), between(a.width, b.width), between(a.walls, b.walls),
  ];
  writeFileSync(`${dir}/light${n}.json`, `${JSON.stringify([land, objects, scene])}\n`);
  ids.push(`    <jsonData id="light${n}" filename="light${n}.json"/>`);
}
writeFileSync(`${dir}/light.xml`, `<resources>\n${ids.join("\n")}\n</resources>\n`);
