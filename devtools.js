const [ST_TITLE, ST_PLAY, ST_DEAD, ST_PAUSE, ST_RES] = Array(5).keys();
const [SPIRE, CRYSTAL, PAD] = [1, 2, 3];
const [OPT_SKY, OPT_LIGHTS, , , OPT_LAND, OPT_SHIP, , OPT_COARSE] = Array.from({ length: 8 }, (_, i) => 1 << i);
const OPT_HALF = 2048, OPT_FLAT = 16384, OPT_CULL = 32768;
const LIGHT_ROWS = 24, LOOKS = ["Dusk", "Night", "Dawn", "Day"], LIGHT_STEPS = 12, STEPS_PER_LOOK = 3;
const ROW = 128, CELL = 64, HALF_WIDE = 512, COLUMNS = 17, RING = 32, LOADED = 20;
const SHIP_AHEAD = 150, WALL_ROOM = 26, FULL_STEER = 430, BEND_PULL = 0.0026, HIT_INVULNERABLE = 1.3;
const REACH = { [SPIRE]: 40, [CRYSTAL]: 50, [PAD]: 48 };
const SCREEN = 466, SPEED_LEAST = 300, SPEED_SPAN = 1150, BOOST_DRAIN = 0.3, CHAIN_STEP = 4, MOST_MULT = 8, DIST_PER_POINT = 24;

const PALE = "#dfe4ff", DIM = "#8e92c4", DARK = "#0d0a26", CARD = "#1b1645";
const RED = "#ff4d78", GREEN = "#5cffb0", BLUE = "#40e0ff", GOLD = "#ffc861", PINK = "#ff8fb0";

const css = (colour) => `#${colour.toString(16).padStart(6, "0")}`;
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const clamp = (n, least, most) => Math.max(least, Math.min(most, n));

function text(ctx, px, words, x, y, colour = PALE, align = "left", size = 12, bold = false) {
  ctx.font = `${bold ? "bold " : ""}${size * px}px sans-serif`;
  ctx.textAlign = align;
  ctx.lineJoin = "round";
  ctx.lineWidth = 3 * px;
  ctx.strokeStyle = DARK;
  ctx.strokeText(words, x, y);
  ctx.fillStyle = colour;
  ctx.fillText(words, x, y);
}

function background(ctx, wide, high) {
  ctx.fillStyle = DARK;
  ctx.fillRect(0, 0, wide, high);
}

function trace(ctx, points) {
  ctx.beginPath();
  for (const [x, y] of points) ctx.lineTo(x, y);
}

function polygon(ctx, points, colour) {
  trace(ctx, points);
  ctx.closePath();
  ctx.fillStyle = colour;
  ctx.fill();
}

function line(ctx, points, colour, width, dash = []) {
  trace(ctx, points);
  ctx.setLineDash(dash);
  ctx.strokeStyle = colour;
  ctx.lineWidth = width;
  ctx.stroke();
  ctx.setLineDash([]);
}

function bar(ctx, x, y, wide, high, share, colour) {
  ctx.fillStyle = "#2a3050";
  ctx.fillRect(x, y, wide, high);
  ctx.fillStyle = colour;
  ctx.fillRect(x, y, wide * clamp(share, 0, 1), high);
}

// ---- The world the watch holds: 32 rows, each kept at its number's last five bits

const WORLD_FIELDS = ["hts", "cols", "cols4", "rcv", "robj", "rfl", "rxl", "rxr", "rfa", "rfb", "rfc", "rfa2", "rfb2", "rfc2", "rlt", "pals", "opals", "mLitHalf", "mGenTop", "mCamRow", "mZf", "mShipRow", "mShipX", "mShipY", "mCamX", "mCamY", "mVx", "mSpeed", "mM", "mDiff", "mState", "mEnergy", "mBoostT", "mInvuln", "mTime"];
const world = (view) => Object.fromEntries(WORLD_FIELDS.map((name) => [name, view[name]]));

const at = (r) => r & (RING - 1);
const oldestRow = ({ mGenTop }) => Math.max(0, mGenTop - RING + 1);
function thing({ robj }, r) {
  const it = robj[at(r)];
  return it ? { row: r, kind: it & 3, x: (it >> 2) - 1024 } : null;
}

/** The flat pieces between two rows as [first column, last column, colour], without haze. */
function strip({ mLitHalf, cols, cols4, rfa, rfb, rfc, rfa2, rfb2, rfc2, rlt, pals }, r) {
  const i = at(r), land = pals[rlt[i]], [from, to, floor, size, colours] = mLitHalf ? [rfa2[i], rfb2[i], rfc2[i], 2, cols4.slice(i * 8, i * 8 + 8)] : [rfa[i], rfb[i], rfc[i], 1, cols.slice(i * 16, i * 16 + 16)];
  const cells = [[from, to, css(land[floor])]];
  for (let c = 0; c < 16; c += size) if (c < from || c >= to) cells.push([c, c + size, css(land[colours[c / size]])]);
  return cells;
}

/** Each strip's first row. The half mesh lays one over every two rows, from an even row. */
function stripRows(w) {
  const long = w.mLitHalf ? 2 : 1, rows = [];
  for (let r = Math.ceil(oldestRow(w) / long) * long; r + long <= w.mGenTop; r += long) rows.push(r);
  return { long, rows };
}

/** RiftView.autopilot, which flies the title screen. */
function autopilot({ rxl, rxr, robj }, row, x) {
  let aim = (rxl[at(row + 3)] + rxr[at(row + 3)]) / 2;
  for (let i = 1; i <= 4; i++) {
    const next = thing({ robj }, row + i);
    if (!next) continue;
    if (next.kind !== SPIRE) aim = next.x;
    else if (Math.abs(next.x - x) < 75) aim = next.x + (next.x > aim ? -95 : 95);
    break;
  }
  return clamp((aim - x) / 60, -1, 1);
}

const SIM_STEP = 1 / 30;

/** RiftView.step played forward to the last row the watch has built. */
function flyOn(w, steering) {
  let { mShipX: x, mVx: vx, mSpeed: speed, mEnergy: energy, mBoostT: boost, mInvuln: safe, mShipRow: row } = w, scraping = false;
  let z = w.mCamRow * ROW + w.mZf + SHIP_AHEAD;
  const path = [[z / ROW, x]], met = new Map(), cruise = w.mState === ST_TITLE ? 480 : 540 + 460 * w.mDiff;
  for (let t = 0; row < w.mGenTop - 1 && t < 12; t += SIM_STEP) {
    const boosting = boost > 0 && energy > 0;
    if (boosting) energy -= SIM_STEP * BOOST_DRAIN;
    boost -= SIM_STEP * 1000;
    speed += (cruise * (boosting ? 1.45 : 1) * (scraping ? 0.55 : 1) - speed) * SIM_STEP * 2.5;
    vx += (steering(w, row, x) * FULL_STEER - vx) * SIM_STEP * 9;
    x += (vx - w.rcv[at(row)] * speed * BEND_PULL) * SIM_STEP;
    z += speed * SIM_STEP;
    safe -= SIM_STEP;
    while (row < Math.min(w.mGenTop - 1, Math.floor(z / ROW))) {
      const it = thing(w, ++row);
      if (!it) continue;
      const reached = Math.abs(x - it.x) < REACH[it.kind] && (it.kind !== SPIRE || safe <= 0);
      met.set(row, { ...it, t, reached });
      if (!reached) continue;
      if (it.kind === SPIRE) { safe = HIT_INVULNERABLE; speed *= 0.5; }
      if (it.kind === PAD) { energy = 1; boost = 1400; }
    }
    const left = Math.max(w.rxl[at(row)], w.rxl[at(row + 1)]) + WALL_ROOM, right = Math.min(w.rxr[at(row)], w.rxr[at(row + 1)]) - WALL_ROOM;
    scraping = x < left || x > right;
    if (scraping) { x = clamp(x, left, right); vx = 0; }
    path.push([z / ROW, x, scraping]);
  }
  return { path, met: [...met.values()] };
}

const main = ({ views }) => views[0];

// ---- Course

const COURSE = [940, 720], MAP = { x: 70, y: 66, across: 0.36, along: 0.205 }, MAP_ROWS = 24, SIDE_X = 500;

const mapSpot = (w, row, x) => [MAP.x + (x + HALF_WIDE) * MAP.across, MAP.y + (MAP_ROWS - 1.6 - (row - w.mCamRow - w.mZf / ROW)) * ROW * MAP.along];

function drawFloorMap(ctx, w) {
  const { long, rows } = stripRows(w);
  for (const r of rows) for (const [from, to, colour] of strip(w, r)) {
    const [x, y] = mapSpot(w, r + long, from * CELL - HALF_WIDE), [right, bottom] = mapSpot(w, r, to * CELL - HALF_WIDE);
    ctx.fillStyle = colour;
    ctx.fillRect(x, y, right - x + 0.4, bottom - y + 0.4);
  }
}

function drawEdges(ctx, px, w) {
  for (const [edge, room] of [[w.rxl, WALL_ROOM], [w.rxr, -WALL_ROOM]]) {
    const points = [];
    for (let r = oldestRow(w); r <= w.mGenTop; r++) points.push(mapSpot(w, r, edge[at(r)] + room));
    line(ctx, points, "#ffffff90", 1.5 * px);
  }
}

function drawThing(ctx, px, kind, x, y, size) {
  if (kind === SPIRE) polygon(ctx, [[x, y - size * 1.2], [x + size, y + size * 0.8], [x - size, y + size * 0.8]], RED);
  else if (kind === CRYSTAL) polygon(ctx, [[x, y - size], [x + size * 0.7, y], [x, y + size], [x - size * 0.7, y]], GREEN);
  else polygon(ctx, [[x, y - size], [x + size, y + size * 0.2], [x + size, y + size], [x, y - size * 0.1], [x - size, y + size], [x - size, y + size * 0.2]], BLUE);
}

function drawReach(ctx, px, w, { row, kind, x }) {
  const [cx, cy] = mapSpot(w, row, x), wide = REACH[kind] * MAP.across, colour = { [SPIRE]: RED, [CRYSTAL]: GREEN, [PAD]: BLUE }[kind];
  line(ctx, [[cx - wide, cy - 5], [cx - wide, cy + 5], [cx - wide, cy], [cx + wide, cy], [cx + wide, cy - 5], [cx + wide, cy + 5]], colour, 2 * px);
  drawThing(ctx, px, kind, cx, cy, 9);
}

function drawPath(ctx, px, w, { path }, colour, dash) {
  line(ctx, path.map(([row, x]) => mapSpot(w, row, x)), DARK, 5 * px);
  line(ctx, path.map(([row, x]) => mapSpot(w, row, x)), colour, 2.5 * px, dash);
}

function drawShipMark(ctx, w) {
  const [x, y] = mapSpot(w, w.mCamRow + (w.mZf + SHIP_AHEAD) / ROW, w.mShipX), lean = w.mVx / FULL_STEER * 6;
  polygon(ctx, [[x + lean, y - 17], [x + 13, y + 8], [x, y + 3], [x - 13, y + 8]], "#fff");
}

/** How hard each row's bend pulls, as arrows beside the map. */
function drawBends(ctx, px, w) {
  const x = MAP.x - 34;
  text(ctx, px, "bend", x, MAP.y - 8, DIM, "center", 11);
  for (let r = w.mCamRow; r <= w.mGenTop; r++) {
    const [, y] = mapSpot(w, r + 0.5, 0), long = -w.rcv[at(r)] * 0.4, colour = Math.abs(long) > 12 ? GOLD : "#8e92c4";
    if (y > MAP.y + MAP_ROWS * ROW * MAP.along - 4 || Math.abs(long) < 1.5) continue;
    line(ctx, [[x - long / 2, y], [x + long / 2, y]], colour, 2 * px);
    polygon(ctx, [[x + long / 2 + Math.sign(long) * 6, y], [x + long / 2, y - 4], [x + long / 2, y + 4]], colour);
  }
}

const NAMES = { [SPIRE]: ["spire", "spires"], [CRYSTAL]: ["crystal", "crystals"], [PAD]: ["boost pad", "boost pads"] };

/** What comes up, with crystals that follow one another counted together. */
function comingUp(met) {
  const groups = [];
  for (const it of met) {
    const last = groups.at(-1);
    if (last?.kind === CRYSTAL && it.kind === CRYSTAL && it.row === last.end + 1) { last.end = it.row; last.items.push(it); } else groups.push({ kind: it.kind, end: it.row, t: it.t, items: [it] });
  }
  return groups;
}

function verdict({ kind, items }) {
  const reached = items.filter((it) => it.reached).length;
  if (kind === SPIRE) return reached ? ["you'd hit it", RED] : ["it misses you", DIM];
  if (kind === PAD) return reached ? ["you'd get it", BLUE] : ["you'd miss it", DIM];
  return reached ? [`you'd get ${reached === items.length ? "all" : reached}`, GREEN] : ["you'd miss them", GOLD];
}

function headline({ mState }, met) {
  if (mState === ST_TITLE) return "The title screen flies itself";
  if (mState === ST_DEAD) return "Wrecked: the third spire ends the run";
  if (mState === ST_RES) return "The benchmark's results are on the watch";
  const hit = met.find((it) => it.kind === SPIRE && it.reached);
  return hit ? `Steer! A spire is ${hit.t.toFixed(1)} s away` : met.length ? "Nothing in your way, even if you let go" : "Clear ahead";
}

function drawComing(ctx, px, x, y, groups, flown, still) {
  text(ctx, px, "Coming up", x, y, "#fff", "left", 14, true);
  if (!still) text(ctx, px, flown ? "what it steers for" : "if you let go", x + 410, y, flown ? GOLD : "#fff", "right");
  if (!groups.length) text(ctx, px, "Nothing on the rows built so far.", x, y + 27, DIM);
  groups.slice(0, 7).forEach((group, k) => {
    const line = y + 27 + k * 25, [words, colour] = verdict(group), n = group.items.length;
    drawThing(ctx, px, group.kind, x + 9, line - 5, 7);
    text(ctx, px, `${n > 1 ? `${n} ` : ""}${NAMES[group.kind][n > 1 ? 1 : 0]}`, x + 28, line);
    if (still) return;
    text(ctx, px, `${group.t.toFixed(1)} s`, x + 190, line, DIM, "right");
    text(ctx, px, flown && group.kind === SPIRE && words === "it misses you" ? "steers round it" : flown ? words.replace("you'd", "it'll") : words, x + 410, line, colour, "right");
  });
}

function drawForces(ctx, px, x, y, w) {
  const middle = x + 205, scale = 205 / FULL_STEER, pull = -w.rcv[at(w.mShipRow)] * w.mSpeed * BEND_PULL;
  text(ctx, px, "What moves the ship sideways", x, y, "#fff", "left", 14, true);
  [["steering", w.mVx, "#fff"], ["the bend", pull, GOLD]].forEach(([words, push, colour], k) => {
    const top = y + 14 + k * 24, long = push * scale;
    ctx.fillStyle = "#2a3050";
    ctx.fillRect(x, top, 410, 16);
    ctx.fillStyle = colour;
    ctx.fillRect(Math.min(middle, middle + long), top, Math.abs(long), 16);
    text(ctx, px, words, long < 0 ? x + 404 : x + 6, top + 13, PALE, long < 0 ? "right" : "left");
    text(ctx, px, Math.abs(Math.round(push)), middle + (long < 0 ? 1 : -1) * 8, top + 13, PALE, long < 0 ? "left" : "right");
  });
  ctx.fillStyle = "#fff";
  ctx.fillRect(middle - 1, y + 10, 2, 48);
}

function drawScore(ctx, px, x, y, { mMult, mChain, mEnergy, mSpeed, mShield, mBoosting, mDiff }) {
  const top = mMult === MOST_MULT, pips = top ? CHAIN_STEP : mChain % CHAIN_STEP;
  text(ctx, px, `Score ×${mMult}`, x, y, mMult > 1 ? GREEN : "#fff", "left", 14, true);
  for (let k = 0; k < CHAIN_STEP; k++) drawThing(ctx, px, CRYSTAL, x + 100 + k * 22, y - 5, 9), k >= pips && polygon(ctx, [[x + 100 + k * 22, y - 12], [x + 105 + k * 22, y - 5], [x + 100 + k * 22, y + 2], [x + 95 + k * 22, y - 5]], DARK);
  text(ctx, px, top ? "the most there is" : `${plural(CHAIN_STEP - pips, "crystal")} more for ×${mMult + 1}`, x + 410, y, DIM, "right");
  text(ctx, px, `Each row flown +${(ROW / DIST_PER_POINT * mMult).toFixed(0)}. Each crystal +${25 * mMult}. A miss or a wall resets it.`, x, y + 21, DIM);

  const rows = [
    ["boost", mEnergy, mBoosting ? GOLD : BLUE, `${(mEnergy / BOOST_DRAIN).toFixed(1)} s left`],
    ["speed", (mSpeed - SPEED_LEAST) / SPEED_SPAN, RED, `${Math.round(mSpeed)}, base ${Math.round(540 + 460 * mDiff)}`],
    ["hits left", mShield / 3, "#50e8ff", `${mShield} of 3`],
  ];
  rows.forEach(([words, share, colour, value], k) => {
    const line = y + 50 + k * 23;
    text(ctx, px, words, x, line);
    bar(ctx, x + 70, line - 10, 190, 11, share, colour);
    text(ctx, px, value, x + 410, line, DIM, "right");
  });
}

const courseTab = {
  name: "Course",
  size: (app) => (main(app).mLoad === LOADED ? COURSE : null),
  draw(ctx, app, px) {
    const view = main(app), w = world(view), title = w.mState === ST_TITLE, still = w.mState === ST_DEAD || w.mState === ST_RES;
    const loose = flyOn(w, title ? autopilot : () => 0), good = title ? null : flyOn(w, autopilot), wide = 2 * HALF_WIDE * MAP.across, high = MAP_ROWS * ROW * MAP.along;
    background(ctx, ...COURSE);
    text(ctx, px, headline(view, loose.met), 16, 28, "#fff", "left", 16, true);
    drawBends(ctx, px, w);
    ctx.save();
    ctx.beginPath();
    ctx.rect(MAP.x, MAP.y, wide, high);
    ctx.clip();
    ctx.fillStyle = CARD;
    ctx.fillRect(MAP.x, MAP.y, wide, high);
    drawFloorMap(ctx, w);
    drawEdges(ctx, px, w);
    for (let r = oldestRow(w); r <= w.mGenTop; r++) { const it = thing(w, r); if (it) drawReach(ctx, px, w, it); }
    if (!still) {
      if (good) drawPath(ctx, px, w, good, GOLD, [3 * px, 6 * px]);
      drawPath(ctx, px, w, loose, title ? GOLD : "#fff", title ? [3 * px, 6 * px] : []);
    }
    for (const it of still || title ? [] : loose.met) {
      if (it.kind !== SPIRE || !it.reached) continue;
      const [x, y] = mapSpot(w, it.row, it.x);
      ctx.beginPath();
      ctx.arc(x, y, 20, 0, 2 * Math.PI);
      ctx.strokeStyle = "#fff";
      ctx.lineWidth = 3 * px;
      ctx.stroke();
    }
    const [, end] = mapSpot(w, w.mCamRow + w.mM, 0);
    ctx.fillStyle = "#0d0a2690";
    ctx.fillRect(MAP.x, MAP.y, wide, end - MAP.y);
    line(ctx, [[MAP.x, end], [MAP.x + wide, end]], PINK, 1.5 * px, [6 * px, 4 * px]);
    drawShipMark(ctx, w);
    text(ctx, px, "the watch draws up to here", MAP.x + wide - 6, end - 6, PINK, "right", 11);
    ctx.restore();
    text(ctx, px, "From above, straightened out", MAP.x, MAP.y - 8, DIM, "left", 11);
    if (!still) text(ctx, px, title ? "dotted: where it will fly" : "white: if you let go", MAP.x, MAP.y + high + 17, title ? GOLD : "#fff", "left", 11);
    if (!still && !title) text(ctx, px, "dotted: how the title's pilot would fly", MAP.x + wide, MAP.y + high + 17, GOLD, "right", 11);

    drawComing(ctx, px, SIDE_X, 66, comingUp(loose.met), title, still);
    drawForces(ctx, px, SIDE_X, 310, w);
    drawScore(ctx, px, SIDE_X, 418, view);
    const notes = [[SPIRE, "The bars are as wide as each thing's reach."], [CRYSTAL, "Land inside a green bar to take the crystal."], [PAD, "A pad fills the boost and fires it for 1.4 s."]];
    notes.forEach(([kind, words], k) => {
      drawThing(ctx, px, kind, SIDE_X + 9, 581 + k * 24, 7);
      text(ctx, px, words, SIDE_X + 28, 586 + k * 24, DIM);
    });
  },
};

// ---- Canyon

const CANYON = [960, 720], VIEW_HIGH = 500;
const EYE = { x: 900, y: 1500, z: -1700 }, LOOK = { x: -20, y: -60, z: 560 }, EYE_ZOOM = 850;

const EYE_AXES = (() => {
  const d = [LOOK.x - EYE.x, LOOK.y - EYE.y, LOOK.z - EYE.z], long = Math.hypot(...d), ahead = d.map((n) => n / long), flat = Math.hypot(ahead[0], ahead[2]);
  const right = [ahead[2] / flat, 0, -ahead[0] / flat];
  return { ahead, right, up: [-ahead[1] * ahead[0] / flat, flat, -ahead[1] * ahead[2] / flat] };
})();

/** A point in units from the watch's camera, along its canyon, to the tab. */
function seen(x, y, z) {
  const d = [x - EYE.x, y - EYE.y, z - EYE.z], dot = (axis) => d[0] * axis[0] + d[1] * axis[1] + d[2] * axis[2], k = EYE_ZOOM / dot(EYE_AXES.ahead);
  return [CANYON[0] / 2 + dot(EYE_AXES.right) * k, 316 - dot(EYE_AXES.up) * k];
}

/** How far the bends have carried each row sideways, as RiftView.halfProject adds them up. */
function sideways({ rcv, mCamRow, mGenTop, mZf }, oldest) {
  const shift = new Map([[mCamRow, 0]]), start = -rcv[at(mCamRow)] * mZf / ROW;
  for (let r = mCamRow, slope = start, off = 0; r < mGenTop; r++) { slope += rcv[at(r)]; off += slope; shift.set(r + 1, off / 8); }
  for (let r = mCamRow - 1, slope = start, off = 0; r >= oldest; r--) { off -= slope; shift.set(r, off / 8); slope -= rcv[at(r)]; }
  return shift;
}

function solids(w) {
  const shift = sideways(w, oldestRow(w));
  return {
    vertex: (r, c) => seen(c * CELL - HALF_WIDE - w.mCamX - shift.get(r), w.hts[at(r) * COLUMNS + c] / 8 - w.mCamY, (r - w.mCamRow) * ROW - w.mZf),
    spot: (r, x, y) => { const k = Math.floor(r), t = r - k; return seen(x - w.mCamX - shift.get(k) - t * (shift.get(k + 1) - shift.get(k)), y - w.mCamY, (r - w.mCamRow) * ROW - w.mZf); },
  };
}

function drawLand(ctx, px, w, { vertex, spot }) {
  const { long, rows } = stripRows(w);
  for (const r of rows.toReversed()) {
    const drawn = r + long <= w.mCamRow + w.mM, behind = r < w.mCamRow;
    ctx.globalAlpha = drawn ? behind ? 0.4 : 1 : 0.28;
    for (const [from, to, colour] of strip(w, r).toSorted((a, b) => a[0] - b[0])) {
      const corners = [vertex(r, from), vertex(r, to), vertex(r + long, to), vertex(r + long, from)];
      polygon(ctx, corners, colour);
      trace(ctx, corners);
      ctx.closePath();
      ctx.strokeStyle = drawn ? "#b9a8ff50" : "#b9a8ff";
      ctx.lineWidth = px * 0.7;
      ctx.stroke();
    }
    ctx.globalAlpha = drawn ? 1 : 0.5;
    for (let k = r + long - 1; k >= r; k--) drawStanding(ctx, w, spot, k);
    ctx.globalAlpha = 1;
  }
}

function drawStanding(ctx, w, spot, r) {
  const it = thing(w, r);
  if (!it) return;
  const floor = w.rfl[at(r)] / 8, { x, kind } = it;
  if (kind === SPIRE) {
    const top = floor + 130 + (at(r) * 37 & 63);
    polygon(ctx, [spot(r, x - 24, floor), spot(r, x, floor - 6), spot(r, x, top)], "#ff8a70");
    polygon(ctx, [spot(r, x, floor - 6), spot(r, x + 24, floor), spot(r, x, top)], "#c0204a");
  } else if (kind === CRYSTAL) polygon(ctx, [spot(r, x, floor + 62), spot(r, x + 20, floor + 34), spot(r, x, floor + 6), spot(r, x - 20, floor + 34)], GREEN);
  else polygon(ctx, [spot(r, x - 34, floor), spot(r, x + 34, floor), spot(r + 0.9, x, floor + 4)], BLUE);
}

function drawFlyer(ctx, px, w, { spot }) {
  const r = w.mCamRow + (w.mZf + SHIP_AHEAD) / ROW, { mShipX: x, mShipY: y } = w;
  polygon(ctx, [spot(r + 0.5, x, w.rfl[at(w.mShipRow)] / 8), spot(r - 0.25, x + 42, w.rfl[at(w.mShipRow)] / 8), spot(r - 0.25, x - 42, w.rfl[at(w.mShipRow)] / 8)], "#0a0d2499");
  polygon(ctx, [spot(r + 0.55, x, y), spot(r - 0.25, x, y + 20), spot(r - 0.3, x - 46, y)], "#fff");
  polygon(ctx, [spot(r + 0.55, x, y), spot(r - 0.25, x, y + 20), spot(r - 0.3, x + 46, y)], "#9aa6d8");
}

function drawCamera(ctx, px, w) {
  const eye = seen(0, 0, 0), far = 700, side = far * 233 / 260, corners = [[-side, side * 0.45], [side, side * 0.45], [side, -side * 0.12], [-side, -side * 0.12]].map(([x, y]) => seen(x, y, far));
  for (const corner of corners) line(ctx, [eye, corner], "#ffffff80", px);
  trace(ctx, corners);
  ctx.closePath();
  ctx.strokeStyle = "#ffffff80";
  ctx.lineWidth = px;
  ctx.stroke();
  ctx.beginPath();
  ctx.arc(...eye, 6, 0, 2 * Math.PI);
  ctx.fillStyle = GOLD;
  ctx.fill();
  text(ctx, px, "the watch looks from here", eye[0] - 12, eye[1] + 4, GOLD, "right");
}

const lightName = (n) => { const look = Math.floor(n / STEPS_PER_LOOK), part = n % STEPS_PER_LOOK; return part ? `${LOOKS[look]} turning to ${LOOKS[(look + 1) % LOOKS.length].toLowerCase()}` : LOOKS[look]; };

function drawLight(ctx, px, x, y, { mLight, mLightRow, mState, mPerf }, { mGenTop }, scene) {
  const flies = mState !== ST_TITLE && mPerf < 0, left = LIGHT_ROWS - (mGenTop - mLightRow) % LIGHT_ROWS;
  text(ctx, px, `Light: ${lightName(mLight).toLowerCase()}`, x, y, "#fff", "left", 14, true);
  text(ctx, px, flies ? `Next change in ${plural(left, "row")}` : "It changes only in a run", x, y + 20, DIM);
  for (let n = 0; n < LIGHT_STEPS; n++) {
    ctx.fillStyle = n === mLight ? GOLD : "#2a3050";
    ctx.fillRect(x + n * 23, y + 34, 20, 10);
  }
  LOOKS.forEach((look, k) => text(ctx, px, look, x + k * 69, y + 62, Math.floor(mLight / STEPS_PER_LOOK) === k ? GOLD : DIM, "left", 11));
  const { width, walls } = { width: scene[11], walls: scene[12] }, middle = x + 136, base = y + 156, wide = width * 0.34, tall = walls * 0.055;
  trace(ctx, [[x, base], [x, base - tall], [middle - wide - 24, base - tall * 0.55], [middle - wide, base], [middle + wide, base], [middle + wide + 24, base - tall * 0.55], [x + 273, base - tall], [x + 273, base]]);
  ctx.closePath();
  ctx.fillStyle = css(scene[7]);
  ctx.fill();
  text(ctx, px, `this light's canyon: ${width * 2} wide`, middle, base + 17, DIM, "center", 11);
}

const PALETTE = [["floor", 0], ["rock", 16], ["high rock", 24]];

function drawPalette(ctx, px, x, y, land) {
  const wide = 8.6, high = 4.5;
  text(ctx, px, "Haze: every colour, near to far", x, y, "#fff", "left", 14, true);
  for (let shade = 31; shade >= 0; shade--) for (let fog = 0; fog < 32; fog++) {
    ctx.fillStyle = css(land[(fog << 5) + shade]);
    ctx.fillRect(x + fog * wide, y + 14 + (31 - shade) * high, wide + 1, high + 1);
  }
  for (const [words, from] of PALETTE) text(ctx, px, words, x + 32 * wide + 8, y + 14 + (31 - from - 3) * high + 4, DIM, "left", 11);
  text(ctx, px, "near", x, y + 176, DIM, "left", 11);
  text(ctx, px, "lost in haze", x + 32 * wide, y + 176, DIM, "right", 11);
}

const canyonTab = {
  name: "Canyon",
  size: (app) => (main(app).mLoad === LOADED ? CANYON : null),
  draw(ctx, app, px) {
    const view = main(app), w = world(view), put = solids(w), scene = view.scenes[view.mLightAt], oldest = oldestRow(w), { long } = stripRows(w);
    background(ctx, ...CANYON);
    ctx.save();
    ctx.beginPath();
    ctx.rect(0, 0, CANYON[0], VIEW_HIGH);
    ctx.clip();
    drawLand(ctx, px, w, put);
    drawCamera(ctx, px, w);
    if (w.mState !== ST_DEAD) drawFlyer(ctx, px, w, put);
    ctx.restore();
    text(ctx, px, `This is the whole world: ${w.mGenTop - oldest + 1} rows`, 20, 28, "#fff", "left", 16, true);
    text(ctx, px, "A new row is made up ahead just as", 20, 50, PALE);
    text(ctx, px, "the oldest one behind is forgotten.", 20, 68, PALE);
    text(ctx, px, "outlined: built, but still lost in the haze", 940, 28, "#cfc4ff", "right");
    text(ctx, px, "faint: already behind you", 940, 50, DIM, "right");
    drawLight(ctx, px, 20, 532, view, w, scene);
    drawPalette(ctx, px, 350, 532, w.pals[w.rlt[at(w.mCamRow)]]);
    text(ctx, px, "Row by row", 725, 532, "#fff", "left", 14, true);
    [[`row ${w.mGenTop}`, "newest, just made"], [`row ${w.mCamRow + w.mM}`, "last one drawn"], [`row ${w.mShipRow}`, "under the ship"], [`row ${oldest}`, "oldest, next to go"]].forEach(([row, words], k) => {
      text(ctx, px, row, 725, 560 + k * 24, GOLD);
      text(ctx, px, words, 800, 560 + k * 24, DIM);
    });
    text(ctx, px, `One strip covers ${plural(long, "row")}.`, 725, 668, DIM);
    text(ctx, px, "Its floor is a single shape.", 725, 688, DIM);
  },
};

// ---- Picture: the frame drawn again as RiftView.renderFull and halfFill draw it

const FRAME_FIELDS = ["mOpt", "mState", "mM", "mCamRow", "mFogEnd", "mTime", "mInvuln", "mBank", "mBoosting", "mHeading", "mSunV", "mSunBmp", "mBoostBmp", "mShipBmps", "mShipEx", "mShipEy", "mShipW", "mShipCy", "mShipP", "mShipX", "mShipY", "mFPQ", "fCr", "fSr", "fPX", "fPY", "fCamX", "fCamY", "fZf", "skyCol", "skyV", "mtnH", "starU", "starV", "sinT", "pts", "rowP", "rowOff", "rowDz", "rowL", "rowR", "rcv", "robj", "rfl", "rlt", "pals", "opals", "cols", "cols2", "cols4", "rfa", "rfb", "rfc", "rfa2", "rfb2", "rfc2", "pX", "pY", "pLife", "pUntil"];
const frameOf = (view) => Object.fromEntries(FRAME_FIELDS.map((name) => [name, view[name]]));

/** A point given in pixels right and up from the horizon's middle, before the roll. */
const rolled = ({ fPX, fPY, fCr, fSr }, right, up) => [fPX + ((right * fCr - up * fSr) >> 10), fPY - ((right * fSr + up * fCr) >> 10)];

function skyShapes(f) {
  const { skyCol, skyV, mtnH, starU, starV, mSunV, mHeading, mOpt } = f, hp = Math.trunc(mHeading), wrap = (n) => (n < -800 ? n + 1600 : n), shapes = [];
  const band = (low, high, colour) => shapes.push({ points: [rolled(f, -440, low), rolled(f, 440, low), rolled(f, 440, high), rolled(f, -440, high)], colour: css(colour) });
  if (mOpt & OPT_SKY) {
    for (let i = 0; i < 6; i++) band(skyV[i], skyV[i + 1], skyCol[i]);
    if (skyCol[9]) starU.forEach((u, i) => { const a = wrap(u - (hp >> 1)); if (Math.abs(a) < 300) { const [x, y] = rolled(f, a, starV[i]); shapes.push({ points: [[x, y], [x + 3, y], [x + 3, y + 3], [x, y + 3]], colour: css(skyCol[9]) }); } });
    const sun = wrap(60 - hp);
    if (mSunV > -65 && Math.abs(sun) < 420) shapes.push({ picture: f.mSunBmp, at: rolled(f, sun, mSunV).map((n) => n - 65) });
    const first = Math.floor(hp / 50), hills = Array.from({ length: 15 }, (_, i) => rolled(f, -350 - hp % 50 + i * 50, mtnH[(first + i) & 31]));
    shapes.push({ points: [...hills, rolled(f, 350 - hp % 50, -4), rolled(f, -350 - hp % 50, -4)], colour: css(skyCol[7]) });
  }
  band(0, -110, skyCol[8]);
  return shapes;
}

const facesAway = ([a, b, c, d]) => (c[0] - a[0]) * (d[1] - b[1]) - (c[1] - a[1]) * (d[0] - b[0]) >= 0;

/** The strips of land from the far one to the near one, each with its walls, floor, edge lights and things standing on it. */
function landStrips(f) {
  const { mOpt, mM: M, mCamRow, mFogEnd, pts, rowP, rowDz, rowL, rowR, rlt, pals, opals, robj, fSr, fCr } = f, half = (mOpt & OPT_HALF) !== 0, long = half ? 2 : 1;
  const fog0 = Math.trunc(mFogEnd * 3 / 10), fmul = Math.trunc((31 << 16) / (mFogEnd - fog0)), flat = half && mOpt & OPT_FLAT, cull = half && mOpt & OPT_CULL, coarseFrom = mOpt & OPT_COARSE ? 3 : 7;
  const strips = [];
  let first = M - long;
  if (half && (mCamRow + first) & 1) first--;
  for (let k = first; k >= (half ? -1 : 0); k -= long) {
    const near = Math.max(0, k), far = k + long, i = at(mCamRow + k), fog = clamp((((rowDz[near] + rowDz[far]) >> 1) - fog0) * fmul >> 16, 0, 31), land = pals[rlt[i]], things = opals[rlt[i]];
    const size = half || k >= coarseFrom ? 2 : 1, colours = half ? f.cols4 : size === 2 ? f.cols2 : f.cols, [from, to, floor] = half ? [f.rfa2[i], f.rfb2[i], f.rfc2[i]] : [f.rfa[i], f.rfb[i], f.rfc[i]];
    const left = half ? Math.min(rowL[near], rowL[k + 1]) : rowL[k], right = half ? Math.max(rowR[near], rowR[k + 1]) : rowR[k], colour = (n) => css(land[(fog << 5) + n]), corner = (row, c) => pts[row * COLUMNS + c];
    const cell = (c) => colours[i * 16 / size + c / size], shapes = [], start = left - left % size, end = right - right % size;
    const wall = (a, b, colourAt) => {
      const along = Array.from({ length: (b - a) / size + 1 }, (_, n) => a + n * size), points = [...along.map((c) => corner(near, c)), ...along.toReversed().map((c) => corner(far, c))];
      if (!(cull && !flat && rowDz[near] >= 512 && facesAway(points))) shapes.push({ points, colour: colour(cell(colourAt)) });
    };
    if (flat) {
      if (from > start) wall(start, from, ((start + from) >> 2) * 2);
      if (end + 2 > to) wall(to, end + 2, (((to >> 1) + (end >> 1) + 1) >> 1) * 2);
    } else {
      for (let c = start; c < from; c += size) wall(c, c + size, c);
      for (let c = end; c >= to; c -= size) wall(c, c + size, c);
    }
    shapes.push({ points: [corner(near, from), corner(near, to), corner(far, to), corner(far, from)], colour: colour(floor) });
    if (mOpt & OPT_LIGHTS && k >= (half ? 1 : 0) && rowDz[k] > 150) {
      const wide = rowP[k] * 5 >> 12, tall = rowP[k] * 30 >> 12, ink = css(things[(fog << 3) + (i & long ? 7 : 1)]);
      for (const c of [from, to]) { const [x, y] = corner(k, c); shapes.push({ points: [[x - wide, y], [x + wide, y], [x - (tall * fSr >> 10), y - (tall * fCr >> 10)]], colour: ink }); }
    }
    const standing = [], close = [];
    for (let row = far - 1; row >= k; row--) {
      const it = row > 0 && robj[at(mCamRow + row)];
      if (!it) continue;
      if (rowDz[row] >= 600 || (it & 3) === PAD) standing.push(...thingShapes(f, row, it, fog, things));
      else if (rowDz[row] > 150) close.push(...thingShapes(f, row, it, 0, opals[rlt[half ? at(mCamRow) : i]]));
    }
    strips.push({ shapes, standing, close });
  }
  return strips;
}

/** RiftView.drawObj: a spire, a crystal or a pad on row k. */
function thingShapes(f, k, it, fog, colours) {
  const { fPX, fPY, fCr, fSr, fCamX, fCamY, mFPQ, mCamRow, mTime, rowOff, rowDz, rowP, rfl, sinT } = f, i = at(mCamRow + k), dz = rowDz[k], kind = it & 3;
  const x = ((it >> 2) - 1024) * 8 - fCamX - rowOff[k], floor = rfl[i] - fCamY, ink = (n) => css(colours[fog * 8 + n]);
  const spot = (a, b, p) => [fPX + (((a * fCr - b * fSr) >> 10) * p >> 15), fPY - (((a * fSr + b * fCr) >> 10) * p >> 15)], scale = (deep) => Math.trunc(mFPQ / deep);
  if (kind === SPIRE) {
    const top = spot(x, floor + (130 + (i * 37 & 63)) * 8, scale(dz)), left = spot(x - 176, floor, scale(dz - 88)), right = spot(x + 176, floor, scale(dz - 88)), back = spot(x > 0 ? x - 176 : x + 176, floor, scale(dz + 88));
    return [{ points: [top, back, x > 0 ? left : right], colour: ink(x > 0 ? 1 : 2) }, { points: [top, left, right], colour: ink(0) }];
  }
  if (kind === CRYSTAL) {
    const y = floor + 272 + (sinT[((mTime >> 3) + i * 40) & 255] * 24 >> 10), p = scale(dz);
    if (dz > 2700) { const [cx, cy] = spot(x, y, p), a = 128 * p >> 15, b = 184 * p >> 15; return [{ points: [[cx, cy - b], [cx + a, cy], [cx, cy + b], [cx - a, cy]], colour: ink(4) }]; }
    const turn = ((mTime >> 2) + i * 29) & 255, sin = (n) => sinT[n & 255], belt = [0, 64, 128, 192].map((n) => spot(x + (128 * sin(turn + n + 64) >> 10), y, scale(dz + (64 * sin(turn + n) >> 10)))), top = spot(x, y + 184, p), bottom = spot(x, y - 184, p);
    return [0, 1, 2, 3].filter((n) => sin(turn + n * 64 + 32) < 0).flatMap((n) => {
      const a = sin(turn + n * 64 + 96), shade = a < -300 ? 3 : a < 400 ? 4 : 5, side = [belt[n], belt[(n + 1) % 4]];
      return [{ points: [top, ...side], colour: ink(shade) }, { points: [bottom, ...side], colour: ink(Math.min(5, shade + 1)) }];
    });
  }
  const x1 = x + rowOff[k] - rowOff[k + 1], near = floor + 8, far = rfl[at(i + 1)] - fCamY + 8, [p, p1] = [rowP[k], rowP[k + 1]];
  return [{ points: [spot(x - 272, near, p), spot(x + 272, near, p), spot(x1 + 272, far, p1), spot(x1 - 272, far, p1)], colour: ink(6) }, { points: [spot(x - 150, near, p), spot(x + 150, near, p), spot(x1, far, p1)], colour: ink(7) }];
}

/** The ship, its flame and the sparks. */
function shipShapes(f) {
  const { mOpt, mState, mTime, mInvuln, mBank, mBoosting, fZf, fCamX, fCamY, fCr, fSr, fPX, fPY, rowOff, mShipP } = f, shapes = [];
  if (!(mOpt & OPT_SHIP)) return shapes;
  if (mState !== ST_DEAD && !(mInvuln > 0 && !(mTime >> 6 & 1))) {
    const deep = fZf + 600, k = deep >> 9, off = rowOff[k] + ((rowOff[k + 1] - rowOff[k]) * (deep & 511) >> 9), x = Math.trunc(f.mShipX * 8) - fCamX - off, y = Math.trunc(f.mShipY * 8) - fCamY, A = fCr * mShipP >> 10, B = fSr * mShipP >> 10;
    const cx = fPX + (x * A - y * B >> 15), cy = fPY - (x * B + y * A >> 15), n = clamp(Math.trunc(mBank * 5 + 5.5), 0, 10);
    shapes.push({ picture: f.mShipBmps[n], at: [cx - (f.mShipW >> 1), cy - f.mShipCy] });
    if (mBoosting) shapes.push({ picture: f.mBoostBmp, at: [cx + f.mShipEx[n] - 14, cy + f.mShipEy[n] - 14] });
  }
  if (mTime < f.pUntil) f.pLife.forEach((life, i) => { if (life > 0) { const x = f.pX[i] >> 4, y = f.pY[i] >> 4, s = life > 400 ? 6 : 4; shapes.push({ points: [[x, y], [x + s, y], [x + s, y + s], [x, y + s]], colour: life > 500 ? "#ffffff" : life > 250 ? "#ffd060" : "#ff5030" }); } });
  return shapes;
}

function paint(ctx, shapes) {
  for (const { points, colour, picture, at } of shapes) if (picture) ctx.drawImage(picture, ...at); else polygon(ctx, points, colour);
}

const PICTURE = [960, 730], DISC = 280;

function disc(ctx, px, column, row, words, note, sky, paintIn) {
  const x = 30 + column * 310, y = 62 + row * 332, k = DISC / SCREEN;
  ctx.save();
  ctx.translate(x, y);
  ctx.scale(k, k);
  const rim = () => { ctx.beginPath(); ctx.arc(SCREEN / 2, SCREEN / 2, SCREEN / 2, 0, 2 * Math.PI); };
  rim();
  ctx.fillStyle = sky;
  ctx.fill();
  ctx.save();
  ctx.clip();
  paintIn();
  ctx.restore();
  rim();
  ctx.strokeStyle = "#8e92c4";
  ctx.lineWidth = 1.5 * px / k;
  ctx.stroke();
  ctx.restore();
  text(ctx, px, words, x + DISC / 2, y + DISC + 18, "#fff", "center", 13, true);
  text(ctx, px, note, x + DISC / 2, y + DISC + 35, DIM, "center", 11);
}

/** Far shapes blue, near ones red. */
const depthColour = (share) => `hsl(${230 - share * 230} 90% ${62 - share * 6}%)`;

const pictureTab = {
  name: "Picture",
  size: (app) => (main(app).mLoad === LOADED && main(app).mState !== ST_RES ? PICTURE : null),
  draw(ctx, app, px) {
    const f = frameOf(main(app)), top = css(f.mOpt & OPT_SKY ? f.skyCol[6] : 0x4a2a6e), sky = skyShapes(f), strips = f.mOpt & OPT_LAND ? landStrips(f) : [], ship = shipShapes(f);
    const land = strips.flatMap((s) => s.shapes), things = strips.flatMap((s) => s.standing), close = strips.flatMap((s) => s.close), cut = Math.ceil(strips.length / 2);
    const paintLand = (some) => { for (const { shapes, standing } of some) { paint(ctx, shapes); paint(ctx, standing); } };
    background(ctx, ...PICTURE);
    text(ctx, px, `One frame: ${sky.length + land.length + things.length + close.length + ship.length} flat shapes, the far ones first`, 20, 30, "#fff", "left", 16, true);
    disc(ctx, px, 0, 0, "1. Sky", `${plural(sky.length, "shape")}, tilted as the ship banks`, top, () => paint(ctx, sky));
    disc(ctx, px, 1, 0, "2. The far strips", "nearly the colour of the haze", top, () => { paint(ctx, sky); paintLand(strips.slice(0, cut)); });
    disc(ctx, px, 2, 0, "3. The near strips", "each covers part of the last", top, () => { paint(ctx, sky); paintLand(strips); });
    disc(ctx, px, 0, 1, "The land without its colours", `${plural(land.length, "shape")}: blue first, red last`, "#0a0820", () => {
      land.forEach(({ points }, i) => { trace(ctx, points); ctx.closePath(); ctx.fillStyle = "#0a0820"; ctx.fill(); ctx.strokeStyle = depthColour(i / land.length); ctx.lineWidth = 2.5; ctx.stroke(); });
    });
    disc(ctx, px, 1, 1, "Things on it", `${plural(things.length + close.length, "shape")}, and the ship as a ready-made picture`, "#0a0820", () => { ctx.globalAlpha = 0.2; paintLand(strips); ctx.globalAlpha = 1; paint(ctx, things); paint(ctx, ship); paint(ctx, close); });
    disc(ctx, px, 2, 1, "4. Together", "without the score, dials, streaks and flashes", top, () => { paint(ctx, sky); paintLand(strips); paint(ctx, ship); paint(ctx, close); });
  },
};

export default [courseTab, canyonTab, pictureTab];
