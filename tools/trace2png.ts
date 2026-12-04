// Rebuilds frames from a draw-call trace (./build.sh trace, then monkeydo).
//   bun tools/trace2png.ts <trace.log> <outDir>
// Each "FRAME n" block becomes <outDir>/frame_n.png. Text is drawn with a
// stand-in 5x7 font inside the box the device reported, so layout is right
// even though the glyphs are not Garmin's.
import { deflateSync } from "node:zlib";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";

const W = 466, H = 466;
const [logPath, outDir] = process.argv.slice(2);
if (!logPath || !outDir) {
    console.error("usage: bun tools/trace2png.ts <trace.log> <outDir>");
    process.exit(1);
}
mkdirSync(outDir, { recursive: true });

let fb = new Float32Array(W * H * 3);
let fill: number | null = null;   // ARGB once setFill has been called
let fg = 0xffffff, bg = 0;
let pen = 1, additive = false;
const stats = { polys: 0, calls: 0 };

function put(x: number, y: number, argb: number) {
    if (x < 0 || y < 0 || x >= W || y >= H) return;
    const i = (y * W + x) * 3;
    const a = ((argb >>> 24) & 255) / 255;
    const r = (argb >> 16) & 255, g = (argb >> 8) & 255, b = argb & 255;
    if (additive) {
        fb[i] = Math.min(255, fb[i] + r * a);
        fb[i + 1] = Math.min(255, fb[i + 1] + g * a);
        fb[i + 2] = Math.min(255, fb[i + 2] + b * a);
    } else {
        fb[i] += (r - fb[i]) * a;
        fb[i + 1] += (g - fb[i + 1]) * a;
        fb[i + 2] += (b - fb[i + 2]) * a;
    }
}
const fillColor = () => (fill !== null ? fill : (0xff000000 | fg));
const strokeColor = () => 0xff000000 | fg;

function poly(pts: number[][], argb: number) {
    let y0 = Infinity, y1 = -Infinity;
    for (const p of pts) { y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1]); }
    y0 = Math.max(0, Math.ceil(y0 - 0.5));
    y1 = Math.min(H - 1, Math.floor(y1 - 0.5));
    for (let y = y0; y <= y1; y++) {
        const yc = y + 0.5, xs: number[] = [];
        for (let i = 0; i < pts.length; i++) {
            const a = pts[i], b = pts[(i + 1) % pts.length];
            if ((a[1] <= yc && b[1] > yc) || (b[1] <= yc && a[1] > yc)) {
                xs.push(a[0] + ((yc - a[1]) * (b[0] - a[0])) / (b[1] - a[1]));
            }
        }
        xs.sort((p, q) => p - q);
        for (let i = 0; i + 1 < xs.length; i += 2) {
            const xa = Math.max(0, Math.ceil(xs[i] - 0.5)), xb = Math.min(W - 1, Math.floor(xs[i + 1] - 0.5));
            for (let x = xa; x <= xb; x++) put(x, y, argb);
        }
    }
}
function disc(cx: number, cy: number, r: number, argb: number, inner = -1) {
    for (let y = Math.max(0, cy - r); y <= Math.min(H - 1, cy + r); y++) {
        for (let x = Math.max(0, cx - r); x <= Math.min(W - 1, cx + r); x++) {
            const d = (x - cx) ** 2 + (y - cy) ** 2;
            if (d <= r * r && d >= inner * Math.abs(inner)) put(x, y, argb);
        }
    }
}
function line(x1: number, y1: number, x2: number, y2: number, argb: number) {
    const dx = x2 - x1, dy = y2 - y1, len = Math.hypot(dx, dy) || 1;
    const nx = (-dy / len) * Math.max(pen, 1) * 0.5, ny = (dx / len) * Math.max(pen, 1) * 0.5;
    poly([[x1 + nx, y1 + ny], [x2 + nx, y2 + ny], [x2 - nx, y2 - ny], [x1 - nx, y1 - ny]], argb);
}

const FONT: Record<string, string> = {
    A: "0e11111f111111", B: "1e11111e11111e", C: "0e11101010110e", D: "1e11111111111e", E: "1f10101e10101f",
    F: "1f10101e101010", G: "0e11101711110f", H: "1111111f111111", I: "0e04040404040e", J: "0702020202120c",
    K: "11121418141211", L: "1010101010101f", M: "111b1515111111", N: "11191513111111", O: "0e11111111110e",
    P: "1e11111e101010", Q: "0e11111115120d", R: "1e11111e141211", S: "0f10100e01011e", T: "1f040404040404",
    U: "1111111111110e", V: "1111111111 0a04".replace(" ", ""), W: "1111111515150a", X: "11110a040a1111", Y: "11110a04040404",
    Z: "1f01020408101f", "0": "0e11131519110e", "1": "040c040404040e", "2": "0e11010204081f", "3": "1f02040201110e",
    "4": "02060a121f0202", "5": "1f101e0101110e", "6": "0608101e11110e", "7": "1f010204080808", "8": "0e11110e11110e",
    "9": "0e11110f01020c", " ": "00000000000000", "+": "0004041f040400", "-": "0000001f000000", ".": "0000000000000c",
};
function text(x: number, y: number, fh: number, tw: number, just: number, str: string) {
    const s = str.toUpperCase();
    const gh = fh * 0.62, cell = tw / Math.max(1, s.length);
    const px = Math.min(gh / 7, cell / 6);
    const h = just & 1 ? 1 : 0, left = (just & 3) === 2;
    let x0 = h ? x - tw / 2 : left ? x : x - tw;
    const yTop = just & 4 ? y - fh / 2 : y;
    const y0 = yTop + (fh - px * 7) / 2;
    for (const ch of s) {
        const g = FONT[ch] ?? FONT["-"];
        const gx = x0 + (cell - px * 5) / 2;
        for (let r = 0; r < 7; r++) {
            const bits = parseInt(g.slice(r * 2, r * 2 + 2), 16);
            for (let c = 0; c < 5; c++) {
                if (bits & (16 >> c)) {
                    poly([[gx + c * px, y0 + r * px], [gx + (c + 1) * px, y0 + r * px],
                          [gx + (c + 1) * px, y0 + (r + 1) * px], [gx + c * px, y0 + (r + 1) * px]], strokeColor());
                }
            }
        }
        x0 += cell;
    }
}

function crc32(buf: Uint8Array) {
    let c = ~0;
    for (const b of buf) {
        c ^= b;
        for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
    }
    return ~c >>> 0;
}
function chunk(type: string, data: Uint8Array) {
    const out = new Uint8Array(12 + data.length), dv = new DataView(out.buffer);
    dv.setUint32(0, data.length);
    out.set(new TextEncoder().encode(type), 4);
    out.set(data, 8);
    dv.setUint32(8 + data.length, crc32(out.subarray(4, 8 + data.length)));
    return out;
}
function save(name: string) {
    const raw = new Uint8Array(H * (W * 3 + 1));
    for (let y = 0; y < H; y++) {
        for (let x = 0; x < W; x++) {
            const i = (y * W + x) * 3, o = y * (W * 3 + 1) + 1 + x * 3;
            const round = (x - W / 2 + 0.5) ** 2 + (y - H / 2 + 0.5) ** 2 <= (W / 2) ** 2;
            raw[o] = round ? fb[i] : 40; raw[o + 1] = round ? fb[i + 1] : 40; raw[o + 2] = round ? fb[i + 2] : 40;
        }
    }
    const ihdr = new Uint8Array(13), dv = new DataView(ihdr.buffer);
    dv.setUint32(0, W); dv.setUint32(4, H); ihdr[8] = 8; ihdr[9] = 2;
    const png = Buffer.concat([
        Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
        chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw)), chunk("IEND", new Uint8Array(0)),
    ]);
    writeFileSync(`${outDir}/${name}.png`, png);
    console.log(`${name}: ${stats.calls} draw calls, ${stats.polys} polygons`);
}

let frame: string | null = null;
const flush = () => { if (frame) save(`frame_${frame}`); };
for (const raw of readFileSync(logPath, "utf8").split("\n")) {
    const ln = raw.trimEnd();
    if (ln.startsWith("FRAME ")) {
        flush();
        frame = ln.slice(6);
        fb = new Float32Array(W * H * 3);
        fill = null; pen = 1; additive = false;
        stats.calls = 0; stats.polys = 0;
        continue;
    }
    if (!frame || ln.length < 1 || ln[1] !== " " && ln !== "C") continue;
    const op = ln[0], a = ln.slice(2).split(" "), n = a.map(Number);
    if ("PORLAoCT".includes(op)) stats.calls++;
    switch (op) {
        case "S": fg = n[0] & 0xffffff; bg = n[1] & 0xffffff; break;
        case "F": fill = n[0] >>> 0; break;
        case "B": additive = n[0] === 3; break;
        case "W": pen = n[0]; break;
        case "C": for (let i = 0; i < W * H; i++) { fb[i * 3] = (bg >> 16) & 255; fb[i * 3 + 1] = (bg >> 8) & 255; fb[i * 3 + 2] = bg & 255; } break;
        case "P": stats.polys++; poly(a.map((p) => p.split(",").map(Number)), fillColor()); break;
        case "O": disc(n[0], n[1], n[2], fillColor()); break;
        case "o": disc(n[0], n[1], n[2] + pen / 2, strokeColor(), n[2] - pen / 2); break;
        case "R": poly([[n[0], n[1]], [n[0] + n[2], n[1]], [n[0] + n[2], n[1] + n[3]], [n[0], n[1] + n[3]]], fillColor()); break;
        case "L": line(n[0], n[1], n[2], n[3], strokeColor()); break;
        case "A": {
            let [cx, cy, r, dir, a0, a1] = n;
            let sweep = dir === 0 ? a1 - a0 : a0 - a1;
            if (sweep <= 0) sweep += 360;
            for (let d = 0; d < sweep; d += 2) {
                const s = dir === 0 ? a0 + d : a0 - d, e = dir === 0 ? a0 + Math.min(sweep, d + 2) : a0 - Math.min(sweep, d + 2);
                const rs = (s * Math.PI) / 180, re = (e * Math.PI) / 180;
                line(cx + r * Math.cos(rs), cy - r * Math.sin(rs), cx + r * Math.cos(re), cy - r * Math.sin(re), strokeColor());
            }
            break;
        }
        case "T": text(n[0], n[1], n[2], n[3], n[4], a.slice(5).join(" ")); break;
    }
}
flush();
