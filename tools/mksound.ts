// Renders every sound file the game plays into resources/audio.
//   bun tools/mksound.ts
// Everything is 16 kHz mono WAV, so the watch has nothing to decode. The
// watch's benchmark played the music at 8, 16 and 48 kHz and the rate made no
// clear difference to a frame, so 16 kHz it stays.
// Everything is synthesised here from a fixed seed, so a rebuild gives the
// same files.
import { mkdirSync, writeFileSync } from "node:fs";

const SR = 16000;
const MSR = 16000;
const OUT = new URL("../resources/audio/", import.meta.url).pathname;
const TAU = Math.PI * 2;

let seed = 12345;
function rnd(): number {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x40000000 - 1;
}

const sine = (p: number) => Math.sin(p * TAU);
const saw = (p: number) => 2 * (p - Math.floor(p)) - 1;
const sq = (p: number) => (p - Math.floor(p) < 0.5 ? 1 : -1);
const pulse = (p: number, w: number) => (p - Math.floor(p) < w ? 1 : -1);
const tri = (p: number) => 4 * Math.abs(p - Math.floor(p) - 0.5) - 1;
// a square with only its first three odd harmonics: bright but not harsh
const soft = (p: number) => sine(p) + sine(p * 3) / 3 + sine(p * 5) / 5;
const bell = (p: number) => sine(p) + 0.5 * sine(p * 2.01) + 0.25 * sine(p * 3.5);
const expo = (a: number, b: number, t: number) => a * Math.pow(b / a, t < 0 ? 0 : t > 1 ? 1 : t);

class Lp {
    y = 0;
    run(x: number, cut: number, sr: number): number {
        const a = 1 - Math.exp((-TAU * cut) / sr);
        this.y += a * (x - this.y);
        return this.y;
    }
}

/** Adds one note to `out`. `wave` gets the phase in cycles, `amp` the time into the note. */
function note(out: Float32Array, sr: number, at: number, len: number, freq: number | ((t: number) => number),
              wave: (p: number) => number, amp: (t: number) => number, gain: number) {
    let p = 0;
    const i0 = Math.round(at * sr), n = Math.round(len * sr);
    for (let i = 0; i < n && i0 + i < out.length; i++) {
        const t = i / sr;
        p += (typeof freq === "number" ? freq : freq(t)) / sr;
        if (i0 + i >= 0) { out[i0 + i] += wave(p) * amp(t) * gain; }
    }
}

/** Filtered noise: `cut` and `amp` are functions of the time into the burst. */
function noise(out: Float32Array, sr: number, at: number, len: number, cut: (t: number) => number,
               amp: (t: number) => number, gain: number, high = false) {
    const lp = new Lp();
    const i0 = Math.round(at * sr), n = Math.round(len * sr);
    for (let i = 0; i < n && i0 + i < out.length; i++) {
        const t = i / sr, x = rnd();
        const y = lp.run(x, cut(t), sr);
        out[i0 + i] += (high ? x - y : y) * amp(t) * gain;
    }
}

const pluck = (d: number) => (t: number) => Math.min(1, t / 0.004) * Math.exp(-t / d);
const hold = (len: number, rel: number) => (t: number) =>
    Math.min(1, t / 0.006) * (t < len - rel ? 1 : Math.max(0, (len - t) / rel));

function echo(x: Float32Array, sr: number, delay: number, fb: number, mix: number) {
    const d = Math.round(delay * sr);
    const wet = new Float32Array(x.length);
    for (let i = d; i < x.length; i++) {
        wet[i] = x[i - d] + wet[i - d] * fb;
    }
    for (let i = 0; i < x.length; i++) { x[i] += wet[i] * mix; }
}

function finish(x: Float32Array, sr: number, peak = 0.9, fade = 0.004): Float32Array {
    let m = 0;
    for (const v of x) { m = Math.max(m, Math.abs(v)); }
    const g = m > 0 ? 1.6 / m : 1;
    // drive into a soft clip so the body is loud on a small speaker
    let m2 = 0;
    for (let i = 0; i < x.length; i++) {
        x[i] = Math.tanh(x[i] * g);
        m2 = Math.max(m2, Math.abs(x[i]));
    }
    const f = Math.round(fade * sr);
    for (let i = 0; i < x.length; i++) {
        let e = 1;
        if (i < f) { e = i / f; }
        if (i >= x.length - f) { e = Math.min(e, (x.length - 1 - i) / f); }
        x[i] = (x[i] / m2) * peak * e;
    }
    return x;
}

function wav(name: string, x: Float32Array, sr: number): string {
    const b = Buffer.alloc(44 + x.length * 2);
    b.write("RIFF", 0); b.writeUInt32LE(36 + x.length * 2, 4); b.write("WAVEfmt ", 8);
    b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22);
    b.writeUInt32LE(sr, 24); b.writeUInt32LE(sr * 2, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34);
    b.write("data", 36); b.writeUInt32LE(x.length * 2, 40);
    let rms = 0;
    for (let i = 0; i < x.length; i++) {
        b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, x[i])) * 32767), 44 + i * 2);
        rms += x[i] * x[i];
    }
    const path = OUT + name;
    writeFileSync(path, b);
    console.log(`${name.padEnd(14)} ${(x.length / sr).toFixed(3)} s  rms ${Math.sqrt(rms / x.length).toFixed(3)}  ${b.length} bytes`);
    return path;
}

const fx = (sec: number) => new Float32Array(Math.round(sec * SR));
const lengths: Record<string, number> = {};
function save(name: string, x: Float32Array) {
    wav(name + ".wav", finish(x, SR), SR);
    lengths[name] = Math.round((x.length * 1000) / SR);
}

mkdirSync(OUT, { recursive: true });

// ---- run starts: an engine winding up under a rising arpeggio
{
    const x = fx(0.78);
    const lp = new Lp();
    let p = 0;
    for (let i = 0; i < x.length; i++) {
        const t = i / SR, u = t / 0.6;
        p += expo(170, 1500, u) / SR;
        const a = Math.min(1, t / 0.05) * (t < 0.5 ? 1 : Math.max(0, 1 - (t - 0.5) / 0.2));
        x[i] += lp.run(saw(p) + 0.5 * saw(p * 1.007), expo(600, 5000, u), SR) * a * 0.5;
    }
    [523, 659, 784, 1047, 1319].forEach((f, k) =>
        note(x, SR, 0.2 + k * 0.085, 0.3, f, (q) => tri(q) + 0.4 * sine(q * 2), pluck(0.16), 0.55));
    save("start", x);
}

// ---- boost pad: a zap upward with a sparkle on the end
{
    const x = fx(0.36);
    note(x, SR, 0, 0.26, (t) => expo(450, 2700, t / 0.22), soft, (t) => Math.min(1, t / 0.004) * Math.exp(-t / 0.2), 0.6);
    note(x, SR, 0, 0.26, (t) => expo(675, 4050, t / 0.22), sine, (t) => Math.exp(-t / 0.15), 0.3);
    note(x, SR, 0.2, 0.16, 3136, bell, pluck(0.06), 0.4);
    save("pad", x);
}

// ---- multiplier up: two bell notes
{
    const x = fx(0.34);
    note(x, SR, 0, 0.2, 1319, bell, pluck(0.09), 0.6);
    note(x, SR, 0.1, 0.24, 1760, bell, pluck(0.11), 0.7);
    save("mult", x);
}

// ---- hit: a crack, then a thud that drops
{
    const x = fx(0.44);
    noise(x, SR, 0, 0.3, (t) => expo(5000, 500, t / 0.25), (t) => Math.exp(-t / 0.07), 1.2);
    note(x, SR, 0, 0.4, (t) => expo(380, 95, t / 0.3), (q) => sq(q) * 0.6 + saw(q * 2) * 0.4,
        (t) => Math.min(1, t / 0.003) * Math.exp(-t / 0.13), 0.7);
    note(x, SR, 0, 0.1, (t) => expo(1500, 600, t / 0.08), soft, (t) => Math.exp(-t / 0.03), 0.4);
    save("hit", x);
}

// ---- wrecked: an explosion over two saws sliding down
{
    const x = fx(1.5);
    noise(x, SR, 0, 1.5, (t) => expo(6000, 250, t / 1.2),
        (t) => Math.exp(-t / 0.38) * (0.75 + 0.25 * sine(t * 31)), 1.4);
    noise(x, SR, 0, 0.06, () => 7000, (t) => Math.exp(-t / 0.02), 1.0);
    for (const d of [1, 1.012]) {
        note(x, SR, 0.02, 1.3, (t) => expo(760 * d, 70, t / 1.1), (q) => saw(q) * 0.7 + sq(q * 0.5) * 0.3,
            (t) => Math.min(1, t / 0.01) * Math.exp(-t / 0.5), 0.4);
    }
    save("wrecked", x);
}

// ---- new best: a fanfare that lands on a chord
{
    const x = fx(1.7);
    const v = (q: number) => soft(q) + 0.35 * sine(q * 2);
    const seq: [number, number, number][] = [[1047, 0, 0.12], [1319, 0.11, 0.12], [1568, 0.22, 0.12],
        [2093, 0.33, 0.3], [1568, 0.66, 0.12], [2093, 0.78, 0.75]];
    for (const [f, at, len] of seq) { note(x, SR, at, len, f, v, hold(len, len > 0.2 ? len * 0.6 : 0.03), 0.5); }
    note(x, SR, 0.78, 0.75, 1319, v, hold(0.75, 0.5), 0.3);
    note(x, SR, 0.78, 0.75, 1568, v, hold(0.75, 0.5), 0.3);
    echo(x, SR, 0.13, 0.3, 0.3);
    save("best", x);
}

// ---- scrape: a short grind
{
    const x = fx(0.2);
    noise(x, SR, 0, 0.2, () => 2200, (t) => (0.6 + 0.4 * sq(t * 70)) * Math.exp(-t / 0.12), 1.0);
    note(x, SR, 0, 0.2, 150, (q) => saw(q) + sq(q * 2.02), (t) => Math.exp(-t / 0.1), 0.35);
    save("scrape", x);
}

// ---- boost: a whoosh that rises
{
    const x = fx(0.5);
    noise(x, SR, 0, 0.5, (t) => expo(700, 5500, t / 0.4),
        (t) => Math.min(1, t / 0.12) * Math.max(0, 1 - Math.max(0, t - 0.3) / 0.2), 0.9, true);
    note(x, SR, 0, 0.45, (t) => expo(300, 1100, t / 0.4), (q) => saw(q) + saw(q * 1.01),
        (t) => Math.min(1, t / 0.1) * Math.max(0, 1 - Math.max(0, t - 0.28) / 0.17), 0.3);
    save("boost", x);
}

// ---- pause and resume: two short notes, down and up
for (const [name, a, b] of [["pause", 880, 660], ["resume", 660, 880]] as [string, number, number][]) {
    const x = fx(0.15);
    note(x, SR, 0, 0.07, a, tri, pluck(0.04), 0.7);
    note(x, SR, 0.06, 0.09, b, tri, pluck(0.05), 0.7);
    save(name, x);
}

// ---- crystals: one step up the scale for each crystal in a chain
[784, 880, 1047, 1175, 1319, 1568, 1760, 2093, 2349, 2637, 3136, 3520, 4186].forEach((f, k) => {
    const x = fx(0.17);
    note(x, SR, 0, 0.1, f, bell, pluck(0.045), 0.6);
    note(x, SR, 0.04, 0.13, f * 1.5, bell, pluck(0.06), 0.6);
    save("crys" + k, x);
});

// ---- music: eight bars at 120 bpm over A minor, F, C, G, twice. The first
// four bars are bass, drums and an arpeggio; the second four add a tune.
{
    const BAR = 2.0, LOOP = BAR * 8;
    const x = new Float32Array(Math.round(LOOP * 2 * MSR));
    const arp = new Float32Array(x.length), lead = new Float32Array(x.length);
    const roots = [110.0, 87.31, 130.81, 98.0];
    const chords = [[440, 523.25, 659.25], [349.23, 440, 523.25], [523.25, 659.25, 783.99], [392, 493.88, 587.33]];
    const tune = [[1319, 0, 1319, 1175, 0, 1047, 1175, 1319], [1047, 0, 1047, 880, 0, 880, 1047, 1397],
                  [1568, 0, 1568, 1319, 0, 1319, 1175, 1047], [1175, 0, 1175, 988, 0, 988, 1175, 1568]];
    for (let pass = 0; pass < 2; pass++) {
        for (let bar = 0; bar < 8; bar++) {
            const t0 = pass * LOOP + bar * BAR, c = bar & 3, ch = chords[c];
            // bass: eighths, the root with its octave on the off-beats
            for (let e = 0; e < 8; e++) {
                const lp = new Lp();
                const f = roots[c] * ((e & 1) !== 0 ? 2 : 1);
                note(x, MSR, t0 + e * 0.25, 0.24, f, (q) => lp.run(saw(q) + 0.6 * sq(q * 2), 1400, MSR),
                    (t) => Math.min(1, t / 0.004) * Math.exp(-t / 0.16), 0.75);
            }
            // arpeggio: sixteenths up and down through two octaves of the chord
            const pat = [ch[0], ch[2], ch[0] * 2, ch[1] * 2, ch[2] * 2, ch[1] * 2, ch[0] * 2, ch[2]];
            for (let s = 0; s < 16; s++) {
                note(arp, MSR, t0 + s * 0.125, 0.2, pat[s & 7], (q) => tri(q) + 0.3 * saw(q), pluck(0.1),
                    bar < 4 ? 0.42 : 0.3);
            }
            // tune: second half only
            if (bar >= 4) {
                for (let e = 0; e < 8; e++) {
                    const f = tune[c][e];
                    if (f === 0) { continue; }
                    const len = (tune[c][(e + 1) & 7] === 0 || e === 7) ? 0.46 : 0.23;
                    note(lead, MSR, t0 + e * 0.25, len, (t) => f * (1 + 0.004 * sine(t * 5.5)),
                        (q) => pulse(q, 0.3) * 0.6 + sine(q) * 0.5, hold(len, 0.05), 0.33);
                }
            }
            // pad: the chord, held quietly
            for (const f of ch) { note(x, MSR, t0, BAR, f, (q) => tri(q) + sine(q * 2) * 0.3, hold(BAR, 0.1), 0.05); }
            // drums: kick on every beat, snare on two and four, hats between
            for (let b = 0; b < 4; b++) {
                const tb = t0 + b * 0.5;
                note(x, MSR, tb, 0.16, (t) => expo(330, 55, t / 0.09), (q) => sine(q) + 0.3 * sq(q),
                    (t) => Math.exp(-t / 0.06), 0.9);
                noise(x, MSR, tb, 0.012, () => 6000, (t) => Math.exp(-t / 0.004), 0.5);
                if ((b & 1) !== 0) {
                    noise(x, MSR, tb, 0.16, () => 3200, (t) => Math.exp(-t / 0.05), 0.75);
                    note(x, MSR, tb, 0.08, (t) => expo(420, 200, t / 0.06), tri, (t) => Math.exp(-t / 0.03), 0.3);
                }
                const open = bar === 7 && b === 3;
                noise(x, MSR, tb + 0.25, open ? 0.2 : 0.04, () => 6500, (t) => Math.exp(-t / (open ? 0.08 : 0.015)), 0.3, true);
                if ((bar & 1) !== 0 && b === 3) {
                    noise(x, MSR, tb + 0.375, 0.03, () => 6500, (t) => Math.exp(-t / 0.012), 0.22, true);
                }
            }
        }
    }
    echo(arp, MSR, 0.375, 0.35, 0.35);
    echo(lead, MSR, 0.375, 0.3, 0.3);
    for (let i = 0; i < x.length; i++) { x[i] += arp[i] + lead[i]; }
    // the second pass carries the echo tails of the first, so it loops cleanly
    const loop = finish(x.slice(x.length / 2), MSR, 0.9, 0);
    const path = wav("music.wav", loop, MSR);
    lengths["music"] = Math.round((loop.length * 1000) / MSR);
}

console.log("lengths in ms:", JSON.stringify(lengths));
