import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Verification aid, compiled only by trace.jungle. Forwards every call to the
//! real Dc and prints it, so tools/trace2png.ts can rebuild the frame.
(:trace)
class FakeAccel {
    var x;
}

(:trace)
class FakeData {
    var accelerometerData;
}

(:trace)
class TraceDc {

    var d;

    function initialize(dc) {
        d = dc;
    }

    function getWidth() { return d.getWidth(); }
    function getHeight() { return d.getHeight(); }

    function setColor(f, b) {
        System.println("S " + f + " " + b);
        d.setColor(f, b);
    }

    function clear() {
        System.println("C");
        d.clear();
    }

    function setFill(c) {
        System.println("F " + c);
        d.setFill(c);
    }

    function fillPolygon(p) {
        var s = "P";
        for (var i = 0; i < p.size(); i++) {
            s += " " + p[i][0] + "," + p[i][1];
        }
        System.println(s);
        d.fillPolygon(p);
    }

    function fillCircle(x, y, r) {
        System.println("O " + x + " " + y + " " + r);
        d.fillCircle(x, y, r);
    }

    function drawCircle(x, y, r) {
        System.println("o " + x + " " + y + " " + r);
        d.drawCircle(x, y, r);
    }

    function fillRectangle(x, y, w, h) {
        System.println("R " + x + " " + y + " " + w + " " + h);
        d.fillRectangle(x, y, w, h);
    }

    function drawLine(x1, y1, x2, y2) {
        System.println("L " + x1 + " " + y1 + " " + x2 + " " + y2);
        d.drawLine(x1, y1, x2, y2);
    }

    function setPenWidth(w) {
        System.println("W " + w);
        d.setPenWidth(w);
    }

    function drawArc(x, y, r, dir, a0, a1) {
        System.println("A " + x + " " + y + " " + r + " " + dir + " " + a0 + " " + a1);
        d.drawArc(x, y, r, dir, a0, a1);
    }

    function drawText(x, y, font, text, just) {
        System.println("T " + x + " " + y + " " + d.getFontHeight(font) + " "
            + d.getTextWidthInPixels(text, font) + " " + just + " " + text);
        d.drawText(x, y, font, text, just);
    }

    function setBlendMode(m) {
        System.println("B " + m);
        d.setBlendMode(m);
    }

    function setAntiAlias(b) {
        d.setAntiAlias(b);
    }

    function setClip(x, y, w, h) {
        d.setClip(x, y, w, h);
    }

    function clearClip() {
        d.clearClip();
    }
}

//! Scripted, fixed-timestep run: title, a stretch of autopilot flying with
//! every input handler poked once, then a crash.
(:trace)
class TraceScript {

    // 0 = dump frames. 1..7 = repeat one piece of the frame inside a single
    // callback until the watchdog fires; the last "BUDGET n" printed says how
    // many fit. 1 whole render, 2 hud, 3 step, 4 ship, 5..7 render cut short
    // after the sky / the projection / the terrain fill.
    // 8 = fly on autopilot in real time with sound and music on; every sound
    // started is logged as "#S time what".
    // 9 = select every options menu item, then run the benchmark.
    // 10 = start a run and feed twist steering a turn each way.
    static const EXP = 0;
    // which mesh the dumped frames use
    static const HALF = true;
    static const FLAT = false;
    static const CULL = true;
    static const DUMPS = [23, 29, 37, 45, 61, 81, 83, 99];

    static var sShown = false;

    //! EXP 9: press every menu item once, then run the benchmark and print
    //! what the results screen would show.
    static function menuTest(view) {
        var f = view.mFrame;
        if (f == 22) {
            var m = view.buildMenu();
            var d = new RiftMenuDelegate(view);
            for (var i = 0; i < 20; i++) {
                var it = m.getItem(i);
                if (it == null || it.getId() == 2003) { break; }
                // a press flips a toggle before onSelect sees it; twice puts it back
                for (var n = 0; n < 2; n++) {
                    if (it instanceof WatchUi.ToggleMenuItem) { it.setEnabled(!it.isEnabled()); }
                    d.onSelect(it);
                    d.onSelect(it);
                }
            }
            System.println("#T opt=" + view.mOpt + " dist=" + view.mDistI + " tilt=" + view.mTilt);
            view.startPerf();
        }
        if (view.mState == ST_RES && !sShown) {
            sShown = true;
            for (var i = 0; i < view.mRes.size(); i++) { System.println("#L " + view.mRes[i]); }
            view.keySteer(1, true);
            view.action(true);
            view.pageResults(-1);
            System.println("#T page=" + view.mResPage);
        }
    }

    static function run(view, dc) {
        var f = view.mFrame;
        if (EXP == 9) {
            menuTest(view);
            return dc;
        }
        if (EXP == 10) {
            // Twist steering. The simulator's heading stays at 0, so moving
            // straight ahead to -0.3 rad is the same as turning the watch
            // 0.3 rad clockwise: the ship should go right while straight
            // ahead drifts back. Then a turn the other way, and a batch from
            // the listener to exercise the #H log line.
            view.mTilt = true;
            view.mTiltRate = 0;
            if (f == 140) {
                view.action(true);
                view.action(false);
            }
            if (f == 160) { view.mH0 = -0.3; }
            if (f == 200) { view.mH0 = 0.4; }
            if (f == 180 || f == 220) {
                var fd = new FakeData();
                fd.accelerometerData = new FakeAccel();
                fd.accelerometerData.x = [10, 20, 30, 55];
                view.onAccel(fd);
            }
            if (f >= 156 && f <= 240 && f % 4 == 0) {
                System.println("#T10 f=" + f + " st=" + view.mState + " x=" + view.mShipX.format("%.1f") + " vx=" + view.mVx.format("%.1f")
                    + " steer=" + view.mTiltF.format("%.3f") + " h0=" + view.mH0.format("%.3f"));
            }
            if (f == 244) { System.println("DONE"); }
            return dc;
        }
        if (EXP == 8) {
            view.mOpt |= OPT_SOUND | OPT_MUSIC;
            if (f == 140) {
                view.action(true);
                view.action(false);
                view.mAuto = true;
            }
            if (f == 700) { System.println("DONE"); }
            return dc;
        }
        view.mFixedDt = 33;
        view.mOpt = (HALF ? (view.mOpt | OPT_HALF) : (view.mOpt & ~OPT_HALF)) | OPT_SOUND | OPT_MUSIC;
        view.mOpt = (FLAT ? (view.mOpt | OPT_FLAT) : (view.mOpt & ~OPT_FLAT));
        view.mOpt = CULL ? (view.mOpt | OPT_CULL) : (view.mOpt & ~OPT_CULL);
        if (f == 24) {
            view.action(true);
            view.action(false);
            view.mAuto = true;
        }
        if (f == 30) {
            view.drag(WatchUi.DRAG_TYPE_START, view.mW / 2);
            view.drag(WatchUi.DRAG_TYPE_CONTINUE, 400);
            view.tap(40, 200);
            view.keySteer(-1, true);
            view.setOpt(OPT_STATS, !view.optOn(OPT_STATS));
        }
        if (f == 31) {
            view.drag(WatchUi.DRAG_TYPE_STOP, 400);
            view.keySteer(-1, false);
            view.back(false);
            view.back(true);
        }
        if (f == 33) {
            view.action(true);
            view.action(false);
            view.setOpt(OPT_STATS, !view.optOn(OPT_STATS));
        }
        if (f == 61) { view.mBoostHeld = true; }
        if (f == 62) { view.mBoostHeld = false; }
        if (f == 82) {
            view.mShield = 1;
            view.mInvuln = 0.0;
            view.die();
        }
        if (f == 76 && EXP > 0) {
            for (var i = 1; i <= 4000; i++) {
                if (EXP == 1) { view.render(dc); }
                else if (EXP == 2) { view.hud(dc); }
                else if (EXP == 3) { view.step(33); }
                else if (EXP == 4) { view.drawShip(dc); }
                else { view.mStop = EXP - 4; view.render(dc); }
                System.println("BUDGET " + i);
            }
        }
        // fast-forward between dumps
        if (f > 24 && f != 83 && f != 32 && view.mState != ST_PAUSE) {
            for (var i = 0; i < 9; i++) { view.step(33); }
        }
        for (var i = 0; i < DUMPS.size(); i++) {
            if (DUMPS[i] == f) {
                System.println("FRAME " + f);
                return new TraceDc(dc);
            }
        }
        if (f == 32) {
            System.println("FRAME 32");
            return new TraceDc(dc);
        }
        if (f == 101) {
            // the scripted crash wrote a high score; do not leave it behind
            Application.Storage.deleteValue("best");
            System.println("DONE");
        }
        return dc;
    }
}
