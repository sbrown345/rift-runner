# Rift Runner Performance Ledger

Target: **24 fps p95** (`frame p95 <= 41.6 ms`) on `fenix9pro51mm` (firmware 7.22, Connect IQ 6.0.3, release build, now `bin/release/Rift.prg`).

Measured with `mj perf` / `mj prof` (timings from `fenix9pro51mm`, firmware 7.22, measured 2026-12-16).

## Summary

| Scenario | Before (p50 / p95 / fps) | After (p50 / p95 / fps) | Delta p95 |
| --- | --- | --- | ---: |
| Play (`wait 2s; press enter; wait 10s`) | 64.20 / **78.54 ms** (15.23 fps) | 37.76 / **40.49 ms** (**26.09 fps**) | **-38.05 ms** |
| Boost + Steer (`wait 2s; press enter; ...`) | 72.01 / **93.20 ms** (13.39 fps) | 37.81 / **40.35 ms** (**26.10 fps**) | **-52.85 ms** |
| Sustained Boost (`wait 2s; press enter; wait 6s; hold enter 3s`) | >93 ms | 38.34 / **41.08 ms** (**25.81 fps**) | within 41.6 ms |
| Title Flyby (`wait 12s`) | 59.41 / **81.87 ms** (16.09 fps) | 38.53 / **40.59 ms** (**25.82 fps**) | **-41.28 ms** |

**Status, 19 Dec:** rows 6, 7, 9, 10, 14 and 15 made the 41.6 ms target by drawing less: two sky bands instead of six, four stars instead of fourteen, a six-peak mountain range instead of fifteen, two-quad crystals instead of the octahedron, flat far crystals and pyramids from 1400 and 1800 instead of 2700, objects cut 300 units before the fog, and far canyon walls drawn as one polygon. The game looked broken, so row 17 puts the drawing back. Its frame times replace the summary above: play is p95 47.5 ms (21 fps), title 50.6 ms. The kept gains come from rows 1, 2, 5, 8b, 11, 12 and 13.

## Experiments

| # | Change | Play p50 / p95 (ms) | `prof` Total (ms/frame) | Decision | Notes |
| --- | --- | --- | ---: | --- | --- |
| 0 | Baseline (release split: `release.jungle` + `manifest-debug.xml`) | 64.20 / 78.54 | 75.33 | baseline | `bytecode` 33.0 ms, `Dc.fillPolygon` 20.05 ms, `Gpu.afterUpdate` 3.49 ms |
| 1 | Enable `dc.setAntiAlias(true)` for `fillPolygon` (`false` around `fillCircle`) | 55.28 / 65.47 | 58.07 (-17.26) | **kept** | AA polygons are 2.1–3.4× faster on fenix 9 Pro (`Dc.fillPolygon` 20.05 → 9.76 ms) |
| 2 | Turn off default `OPT_CULL` (`OPT_DEF`, `ov=5`) | 53.53 / 64.46 | 55.03 (-3.04) | **kept** | With AA polygons, bytecode cross-product cull cost (-4.16 ms bc) exceeded saved draws (+1.49 ms nat) |
| 3 | `dc.setClip` around `drawArc` HUD meters | 54.16 / 64.80 | — | **reverted** | `Gpu.afterUpdate` moved only -0.19 ms while CPU overhead grew |
| 4 | Fuse `halfProject` strip bounds, drop odd-row `rowP`/bounds & nested `rL`/`rR` merge loop, skip row-0 floor interior | 52.09 / 60.61 | 52.56 (-2.47) | **kept** | `halfProject` 10.19 → 8.02 ms |
| 5 | Pre-render 11 banked 3D ship sprites into `BufferedBitmap`s during `loadStep` | 48.85 / 54.48 | 47.56 (-5.00) | **kept** | `drawShip` 7.53 → 1.72 ms; fixed camera elevation/shadow projection in next step |
| 6 | Bake sun sprite, shared-point sky bands, additive mountain stepping, cull off-screen stars, fix ship sprite camera elevation | 46.70 / 50.76 | 45.90 (-1.66) | **kept** | `renderFull` 8.16 → 5.47 ms |
| 7 | Rewrite `drawObj` with factored `A/B`, 2-facet spinning crystal, lower far LOD | 43.87 / 48.63 | 42.31 (-3.59) | **kept** | `drawObj` 7.32 → 4.24 ms |
| 8a | Replace HUD `drawArc` with 26-vertex AA polygons + pre-rendered `'0'..'9'` score digits + cache loading title text | 48.41 / 60.26 | 49.16 | **partial** | 26-vertex polygons cost 5.5 ms CPU (reverted); kept digit sprites (`txt` 1.05 → 0.60 ms, zero 4.6 ms spike) & loading text cache |
| 8b | Restore `drawArc`, keep digit sprites + loading text cache | 42.89 / 48.70 | 42.38 | **kept** | Zero `repeatedText` / `redrawnBuffers` findings |
| 9 | Far-strip LOD (`quads8`: 4-cell-wide quads for `k >= 4`) + sparse far-row projection | 42.39 / 53.31* | 37.44 (-4.94) | **kept** | `halfFill` 16.27 → 12.06 ms, `halfProject` 7.69 → 6.52 ms (*hit spire in `perf` run); spotted transition-row T-junction |
| 10 | Stitch `k = 4/5` transition vertices onto `quads8` edges, skip odd columns in `genRow` when `mLitHalf`, `sinT` + reciprocal multiplies in `step`, `sinT` roll in `renderFull` | 43.13 / 46.94 | 36.46 (-0.98) | **kept** | 100% watertight seams; `genRow` 0.86 → 0.28 ms |
| 11 | Pre-render HUD rim arcs (`mArcBmps`, clipped vertically) & shield dot bars (`mShldBmps`), cheap red hit flash bars | 40.45 / 43.83 | 37.14 | **kept** | `Gpu.afterUpdate` 6.54 → 4.27 ms (-2.27 ms); broke 24.5 fps average |
| 12 | Bake shadow + idle cyan thruster into ship sprites, shared-point sky quads, cropped sun sprite | 39.54 / 44.50 | 35.91 (-1.23) | **kept** | `drawShip` 1.73 → 0.71 ms, `renderFull` 5.46 → 4.49 ms |
| 13 | Gate per-stage `System.getTimer()` behind `timing`, pass `t0` to `music(t0)`, tighten `lim` 551→490, unroll object loop, lazy `mTri`/far-fog cull in `drawObj`, inline score digits | 38.30 / 40.93 | 33.53 (-2.38) | **kept** | Passed 41.6 ms budget on Play, Boost+Steer, and Title |
| 14 | Farthest strips (`k >= 6`) 1-quad-per-wall with `k = 6/7` linear stitch, 2-divide close spires, baked orange boost flare, Q4 integer particles, split `loadAudio` across steps | 38.48 / 41.56 | 27.55 (-5.98) | **kept** | `onUpdate` work 75.33 → 27.55 ms (-47.79 ms, 2.73× faster) |
| 15 | Fix `mTxW` widths for cached title strings, cap particles to 8 & rate-limit wall-scrape sparks, 2-band sunset over twilight clear | **37.76 / 40.49** | **26.98 (-48.35)** | **kept** | All 4 scenarios (Play, Boost+Steer, Sustained Boost, Title) pass `p95 <= 41.6 ms` |
| 16 | Controls from mj's input findings (18 Dec): steer by pressing a screen half (two `Selectable`s, one step per press, repeating every 300 ms while held), UP/DOWN one step per press, START tap boosts, drag steering removed, sound off at launch | 39.4 p95 (play) | — | **kept** | `perf.json` now has `perf/` baselines. Boost+Steer 38.0, Sustained Boost (START taps) 39.8, Title 40.2 ms p95. Dragging used to cost 25.5 → 17 fps in mj. `hold-steer` reads 44.5 ms only because mj's `drag` step sends drag events from the first moment, which a finger at rest on the watch does not |
| 17 | Put back the detail rows 6, 7, 9, 10, 14 and 15 removed: `halfProject`, `halfFill` and `drawObj` from 361858f, six sky bands, fourteen stars, the fifteen-peak range, float camera roll. Kept the sun, ship, HUD and digit sprites, the antialiased fills and timer gating | 47.5 p95 (play) | — | **kept** | A fixed-step A/B on one world showed the far-wall LOD flattened visible ridges. Boost+Steer 47.7, Sustained Boost 47.7, Title 50.6 ms p95. `perf/` baselines rewritten |
| 18 | Light and canyon shape that change with distance (`tools/mklight.ts`), stars above the screen no longer drawn | 51.2 p95 (play, mean of 45 starts) | 46.0 (was 45.9) | **kept** | 24 Dec, firmware 8.26 costs. Same 1300-frame autopilot route with the shape held still: 45.9 → 46.0 ms/frame. Play from 45 start times: p50 45.7 → 46.1, p95 50.9 → 51.2 ms, standard error 0.3. Each new step of the light loads for about 8 ms in one frame, every 24 rows. `perf/` baselines rewritten: the suite's short runs now meet other scenery |
