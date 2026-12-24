<img src="assets/icon.svg" width="64" height="64" alt="">

# Rift Runner

Rift Runner, a 3D canyon flyer for the Garmin fenix 9 Pro 51mm. Written in Monkey C against Connect IQ SDK 9.3.

<p align="center">
  <img src="docs/title.png" width="32%" alt="Rift Runner title screen.">
  <a href="docs/flight.mp4"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/run.png">
    <img src="docs/flight.png" width="32%" alt="The ship banks between crystal pickups and red spires.">
  </picture></a>
  <img src="docs/boost.png" width="32%" alt="The ship accelerates through the canyon.">
</p>

**[Fly through the canyon (MP4)](docs/flight.mp4)** · Recorded in [monkeyjump](https://github.com/sbrown345/monkeyjump).

The film cuts between four parts of one run: dusk, night, dawn and day.

## Playing

Fly down the canyon, collect crystals, miss the red spires. Three hits and you are wrecked.

| Input | Title | In a run |
| --- | --- | --- |
| START | start | boost for a moment |
| UP / DOWN | | one step left / right per press |
| BACK | exit | pause, then quit |
| Press the left or right half of the screen | start | one step that way, repeated while the finger stays down |
| Speaker icon | sound on or off | |
| Twist or tilt the wrist | | steer, if wrist steering is switched on |
| Hold UP, the menu gesture | options | options, and the run pauses |

Crystals in a row raise the score multiplier. Scraping a wall or missing a crystal resets it. Blue pads refill boost. The left arc is boost energy, the right arc is speed.

The light and the canyon change as you fly: dusk turns to night, dawn and day, then dusk again. Night is wide and low, dawn narrow and tall.

The controls follow what monkeyjump measured on the fenix 9 Pro (firmware 7.22) in December 2026. A finger sliding over the screen costs the watch about 8 ms a drag event, enough to drop a scene this heavy below 10 fps, while a finger resting on a half costs nothing. So the screen steers by presses: two invisible `Selectable`s, one per half, are the only thing that hears a finger land. Every press does one thing, steer, wherever it lands. Holding a button is not a control, because a held DOWN opens the wearer's shortcut and a held UP the menu. Every launch starts silent. Tap the crossed-out speaker, or TAP FOR MUSIC under it, on the title or pause screen to turn sound on for that launch. Sound and Music, the first two options, do the same.

## Options and the benchmark

The options menu switches parts of the game on and off: the half-resolution mesh, back-face culling, flat walls, sound, sound files or tone beeps, beeps over the music, music, the sky, edge lights (two extra sprites per row), coarse walls, antialiased HUD arcs, view distance, frame chaining, and wrist steering. Wrist steering is off by default. Choose twist or tilt at 3, 4 or 5 accelerometer samples a second. Debug builds also offer a stats overlay. Settings are saved.

"Run benchmark" rebuilds the same world every time. It first times raw operations, one a frame: an arithmetic loop, vertex writes, full-screen fills, small and medium polygons with and without a colour change, triangles against 12-sided polygons, rectangles, lines, circles, text, arcs, starting a tone, reading the accelerometer, a vibration, generating four rows of world, drawing the ship, drawing the HUD, blitting a small off-screen bitmap, stepping the game, starting four sound files, starting the music, asking the audio player for its state, and asking for the compass heading. Then it flies 30 fixed steps into the world, freezes the scene and renders it for 40 frames under each of 10 configurations. Most use the half-resolution mesh and differ from "half" by one switch, so the difference between two rows is the cost of that switch. One row runs with the music playing, to show what playback costs a frame. The last is the full mesh, for comparison. The raw costs come first so that a run cut short still has them. It takes about a minute on the watch. The results stay on screen and are saved for "Last results". Debug builds also print the results.

On a watch, debug output lands in `GARMIN/APPS/LOGS/RiftRunner.TXT` if that file exists before the app starts. With stats on, the app logs a stage breakdown every 32 frames, including the time spent reading the accelerometer and generating rows. Each debug launch logs a `#V` line with the build number, the options in force, the watch software and Connect IQ versions, and whether the watch has the Audio module.

## Sound

The fenix 9 has a speaker and, from Connect IQ 6.0.3, the Audio module, so the game plays sound files. The module is in watch software 6.74 and missing from 5.31; the SDK lists 6.48 as the first with it. Without it the options menu says so and the game falls back to tones.

`tools/mksound.ts` synthesises every file as 16 kHz WAV: 23 effects and a 16-second music loop. There are effects for starting a run, crystals (each one in a chain is a step further up a scale), a multiplier going up, boost pads, boosting, scraping, a hit, the wreck, a new best, pause and resume.

Two measurements on the watch shape how they are used. A `play()` call blocks: about 20 ms in the middle of a run, 80 ms when it follows another straight away, and 240 ms when nothing has played for a few seconds. So only the big moments play as files: the start, a hit, the wreck, a new best and pause. And `Audio.Output` plays one source at a time, so each of those stops the music, which picks up where it left off afterwards. "Beeps over music" sends the small effects (crystals, pads, boost, scrape) out as tones on top; whether the watch mixes the two well is not checked yet.

The music was Opus at first. It added 16 ms to a 74 ms frame while it played, and it sometimes fell silent after an effect until the loop came round, which points at seeking in an Opus file. WAV needs no decoding and seeks exactly, at the cost of a 512 KB file. It adds 9 ms to the same frame and did not drop out in a run on the watch. A benchmark run that played the loop at 8, 16 and 48 kHz put the cost at 9, 15 and 12 ms a frame, which is within the run-to-run noise, so the sample rate does not matter and the file stays at 16 kHz. The loop restarts from the playback state callback, with a timer as the fallback, and the game restarts music that the watch reports as stopped part-way. With stats on, every sound started and every state change is logged with how long the call took.

"Sound files" off switches to the older tone engine, which uses `Attention.playTone`: every sound is a short list of notes and the music is eight one-second bars, one `playTone` call each. In the simulator those calls queue up and play one after another, which sounds bad.

"Sound test" in the options menu plays a system beep, then the app's own tones, then a sound file, one per press, and says which it is playing. On a silent watch that shows where the sound stops.

To rebuild the sound files:

```sh
bun tools/mksound.ts
```

## Lettering

The title, score and messages use the game's own slanted font in three sizes. The big size has a rift cut through every letter. `tools/mkfont.ts` draws it from stroke lists into `resources/fonts`:

```sh
bun tools/mkfont.ts
```

## Building

```sh
CIQ_KEY=/path/to/developer_key.der ./build.sh        # bin/RiftRunner.prg
CIQ_KEY=/path/to/developer_key.der ./build.sh run    # also push to a running simulator
```

`build.sh` reads the SDK path from Garmin's `current-sdk.cfg` on a Mac or Linux. Set `CIQ_SDK` to use another SDK. To sideload, copy `bin/RiftRunner.prg` to `GARMIN/APPS` on the watch. On a Mac, where the watch only speaks MTP, `tools/mtp.py` does that through libmtp: it lists a folder, finds one by name, and gets, puts or deletes a file. It locates `libmtp.9.dylib` in the Nix store automatically (see the top of `tools/mtp.py`).

With [monkeyjump](https://github.com/sbrown345/monkeyjump), build, play and time it without a watch:

```sh
mj build .                 # bin/Rift.prg, the debug build
mj build . --release       # bin/release/Rift.prg
mj run bin/release/Rift.prg "wait 2s; press enter; wait 3s; shot out/run.png"
mj perf-suite perf.json    # compare frame times with perf/
```

`mj web . out/rift.html --build --debug` makes a page to play in a browser, and its DevTools have three extra tabs. Course maps the canyon from above with what is about to arrive and where the ship is heading, Canyon shows the whole world and the watch's view of it from outside, and Picture builds the frame up layer by layer.

## How it stays fast

Monkey C is a bytecode VM, so the renderer is built around doing as little in bytecode as possible and leaving pixels to the native `fillPolygon`.

- The terrain is a 16 x 20 grid of quads. Each quad is an array of four references to shared point arrays, built once. A frame rewrites two numbers per vertex and the polygons follow, so drawing a quad writes nothing.
- Projection is integer fixed point. One divide per row, two multiplies per vertex. Camera roll, perspective, the screen centre and the camera height are folded into two per-row factors and two accumulators that step across the row with adds.
- The whole floor of a strip is one quad, and the vertices under it are never projected.
- Columns that cannot reach the round screen at a given depth are skipped, for vertices and quads.
- Strips from the 8th on use quads two cells wide and project every other vertex. The generator snaps the floor edges to even columns so the two resolutions meet without special cases.
- The half-resolution mesh, on by default, goes further: every strip is two rows deep and every cell two columns wide, which is about a third of the polygons and vertices. Strips hang on even world rows so nothing swims as the camera advances, and the strip the camera stands in is cut at the near plane by interpolating between the rows behind and ahead. The generator lights these double strips when their far row is built.
- "Back-face cull" in the options, off by default, makes the half mesh skip wall quads that face away. The far side of a ridge is always covered by a nearer face, so drawing it buys nothing. The test is the sign of the cross product of the quad's screen diagonals. It removes about a fifth of the terrain polygons in the simulator traces, but now that polygons are antialiased the test costs more bytecode time than the skipped polygons save (row 2 of [PERF-LEDGER.md](PERF-LEDGER.md)). The full mesh does not cull: its renderer has no stack room left for the extra locals.
- "Flat walls", off by default, draws each wall of a half-mesh strip as one polygon in one colour, which halves the terrain polygons again. Those polygons are concave and can cross themselves, and whether the watch fills them correctly is not checked yet.
- Terrain heights, slope lighting and objects are computed once per row as it enters the far edge, and kept in a 32-row ring. Only the mesh in use is lit, since lighting is most of what a new row costs. Switching meshes relights the rows on screen over three frames. A frame only looks colours up, through a fog palette indexed by distance.
- The light changes in 12 steps, one every 24 rows of a run. `tools/mklight.ts` works out each step's fog palette, sky, sun height and canyon shape beforehand, as JSON in `resources/light`. A step loads as its first row is built at the far edge, so new land brings its light with it, and at most two palettes are held. The sky then follows one colour a frame.
- Curves are a per-row shear, the old racing-game trick, so every row stays at one depth and needs one divide.
- Fills use `setColor`, not `setFill`. In the simulator's watchdog accounting `setFill` costs about three times as much per call. That means opaque colours only, no alpha.
- A run starts wherever the title fly-by is. Nothing is rebuilt on START.

Frame pacing: Connect IQ timers bottom out at 50 ms, which is 20 fps. The app runs three of them a third of a period apart for a 60 Hz tick. A frame that takes longer than a tick also asks for the next frame itself before it returns, which in the simulator runs frames back to back. A governor shortens the draw distance when the watch cannot keep up.

## Limits I measured, and ones I could not

The simulator kills a callback after roughly 200k bytecodes. One full frame is about a seventh of that. Start-up costs more than the allowance in total, so it is spread over the first 20 frames, each no heavier than a normal frame.

Real hardware may allow less than the simulator, and may allow fewer than three timers. Asking for too many timers is a fatal error, so the app saves the count it is about to try and, if it died before confirming it, uses the last count that worked on the next launch. The first launch on such a device would crash once.

On a fenix 9 Pro 51mm the first build ran at about 11 fps. That build dropped to one timer when frames got slow, and it had no way to say where the time went, which is what the benchmark is for.

The benchmark on the watch, full mesh at view distance 14: a frame took 115 ms, of which 73 ms was terrain polygons, 15 ms projection, 9 ms sky, 7 ms the ship and objects, 4 ms HUD. The cost is per draw call, not per pixel. A full-screen polygon took about 0.7 ms and a 24 x 10 pixel one with its `setColor` about 0.95 ms, while the bytecode ran about 12 microseconds per simple loop iteration. Asking for the next frame from inside `onUpdate` made no difference on the watch. That is why the half-resolution mesh cuts polygons and not pixels.

The half-resolution mesh on the watch, same frozen scene: 78 ms at view distance 14, 67 ms at 10 and 96 ms at 20, against 122, 102 and 156 ms for the full mesh. Back-face culling was worth 2.6 ms and flat walls 3.4 ms. A polygon costs about 0.18 ms plus 0.06 ms per corner whatever its size, a small rectangle 0.12 ms, a line or circle 0.15 ms, one `drawText` 2.4 ms and one `playTone` 3.5 ms.

The largest single cost in real play turned out not to be drawing. `Sensor.getInfo()`, which tilt steering calls for the accelerometer, stalls the app for about 110 ms a call. The time is in the call itself, not in reading the result, and an `Info` object kept from an earlier call does not update. The sensor data listener costs nothing to read but hands over one batch a second. The watch refuses a period of 0.1 s, never calls back with a period of 0, allows one listener only, and registering again just restarts its second. Sensor events also come once a second, and each seems to stall the app as a read does. The SDK's own symbol tables hold no undocumented sensor call. So steering takes the newest sample of each batch for free, after checking that batches agree with reads, and fills the rest of the second with reads. The reads take their timing from the batch: samples are wanted at even steps after it, and the step that lands where the next batch is due is left to the batch. In the tilt modes, "Wrist mode" sets the step: 3, 4 or 5 samples a second, which is 2, 3 or 4 paid reads and roughly 22, 33 or 44 percent of the time. More samples steer with less lag and fewer give faster frames. In a run on the watch with 3 paid reads a second, reading took 37 ms of a 103 ms frame, more than the terrain. Tilt steering still responds later than the buttons or the touch screen do.

A read used to be made inside the game step. The frame then showed the world as it was before the stall, and the next frame jumped to catch up, with the step capped at 100 ms, so the game also ran slow. The read now comes first and the frame is timed after it, so a frame with a read shows the world where it is. Steps longer than 90 ms are taken in pieces so the ship cannot pass through anything.

For one build the benchmark had a tilt lab that looked for a sensor setup under which a read is cheaper. It timed four reads under each of nine setups: the plain listener at 25 Hz, the accelerometer at the watch's fastest rate (100 Hz, from `getMaxSampleRateForSensorType`; the older `getMaxSampleRate` reports 50), accelerometer with gyroscope and magnetometer, synchronised accelerometer and gyroscope, no listener, sensor events on, the heart rate sensor enabled, every other sensor disabled, and an activity recording running. Every setup came out between 104 and 115 ms a read, and a read made inside the listener's callback took 115 ms. So nothing an app can set makes the accelerometer cheaper to read.

The same lab found the way out. `Activity.getActivityInfo()` takes 1.4 ms a call on the watch, and its compass heading changed every 20 to 45 ms while the watch moved. "Twist" steering uses that: it steers by how far the watch has turned, clockwise seen from above for right, since the run began. Full lock is 22 degrees past a dead zone of 3. The heading is read once a frame, so there are no stalls and steering is as fresh as the frame. Straight ahead follows the watch, quickly inside the dead zone and slowly outside it, so turning your body does not steer for long and a held turn fades over a few seconds. Starting or resuming a run sets straight ahead to where the watch points. Twist is the default wrist mode. While it steers, the first 90 batches from the listener log how the heading and the accelerometer moved over the same second (`#H` lines), to show how the two gestures relate on a wrist.

Text is the dearest thing to draw and a bitmap the cheapest: one `drawText` takes 2.4 ms and drawing a 160 x 48 bitmap 0.15 ms. So the score, the multiplier, the stats lines and the title text are each drawn into an off-screen bitmap when they change, and the bitmap is what a frame draws. The score's bitmap is redrawn every fourth frame. The ship takes 6.5 ms a frame. The HUD with stats took 10.8 ms before this and 3.3 ms after.

The benchmark needs the screen awake. A run on the watch stalled for 96 seconds in the middle, which looks like the display timing out, so the benchmark now asks for the backlight as it goes.

In the simulator on a Mac the game holds about 40 fps and is limited by the simulator's polygon filling, not by the bytecode.

Twist steering assumes the heading grows as the watch turns clockwise, as a compass bearing does: if it steers backwards, flip the sign of `d` in `step()`. Tilt steering assumes the accelerometer's x axis reads positive when the right side of the watch drops. If it steers backwards on the wrist, flip the sign in `step()`.

## Checking it

Before [monkeyjump](https://github.com/sbrown345/monkeyjump) existed (which grew out of the watch measurements above), I could not take simulator screenshots from a script, so there is a trace build instead.

```sh
CIQ_KEY=... ./build.sh trace
monkeydo bin/RiftTrace.prg fenix9pro51mm > trace.log    # stop it after it prints DONE
bun tools/trace2png.ts trace.log out/
```

The trace build runs a fixed script at a fixed timestep: title, an autopilot run that calls every input handler once, a pause, a boost and a crash. On chosen frames it wraps the `Dc` and prints every draw call. `trace2png.ts` rasterises those into PNGs. The geometry and colours are what the app drew. The glyphs are not Garmin's.

`TraceScript.EXP` in `source/TraceDc.mc` turns the same build into a cost meter. It repeats one part of the frame inside a single callback until the watchdog fires and reports how many fit. Set to 8, it flies on autopilot in real time with sound and music on and logs every sound and every start of the music loop. Set to 9, it selects every options menu item and then runs the benchmark, which is how the menu and benchmark code get exercised without pressing buttons. `TraceScript.HALF`, `FLAT` and `CULL` pick how the dumped frames are drawn.

Created in [T3 Code](https://t3.codes).
