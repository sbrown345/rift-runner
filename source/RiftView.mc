import Toybox.Activity;
import Toybox.Application;
import Toybox.Attention;
import Toybox.Audio;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// World layout. The hot loops below use these as literals (17, 16, 31, 512 ...)
// so the VM never pays for a constant lookup; keep both in sync.
//   grid      16 cells / 17 vertices across, 64 units wide, 128 units deep
//   ring      32 rows of world data, indexed by (row & 31)
//   draw      up to 20 strips of quads, 21 vertex rows; strips from the 8th
//             on are drawn at half the column resolution
// Fixed point: lateral/vertical in Q3 (1/8 unit), depth in Q2 (1/4 unit),
// sin/cos in Q10, projection scale in Q12.
const MAXM = 20;
const ST_TITLE = 0;
const ST_PLAY = 1;
const ST_DEAD = 2;
const ST_PAUSE = 3;
const ST_RES = 4;       // benchmark results on screen
const STEP_MS = 180;        // one press steers at full lock this long
const STEP_REPEAT_MS = 300; // a finger held on one half steps again this often
const BOOST_TAP_MS = 900;

(:debug)
const DIAGNOSTICS = true;
(:release)
const DIAGNOSTICS = false;

// Options. Most are in the options menu; the rest exist so the benchmark can
// switch one stage off at a time.
const OPT_SKY = 1;
const OPT_LIGHTS = 2;
const OPT_AA = 4;
const OPT_HUD = 8;
const OPT_LAND = 16;
const OPT_SHIP = 32;
const OPT_CHAIN = 64;
const OPT_COARSE = 128;
const OPT_EMPTY = 256;
const OPT_FREEZE = 512;
const OPT_STATS = 1024;
const OPT_HALF = 2048;  // half-resolution mesh
const OPT_SOUND = 4096;
const OPT_MUSIC = 8192;
const OPT_FLAT = 16384; // half mesh only: each wall of a strip is one polygon
const OPT_CULL = 32768; // half mesh only: skip wall quads that face away
const OPT_WAV = 65536;  // sound files through the Audio module, not tone beeps
const OPT_BEEP = 131072;    // small effects as tones while sound files are on
const OPT_DEF = 79997; // sky, smooth HUD, HUD, land, ship, chaining, half mesh, sound, music, sound files (cull off: AA polys are faster than bytecode cull)
const MUS_MS = 16000;   // length of the music loop

class RiftView extends WatchUi.View {

    // ---- tables
    var sinT;
    var hts;            // [32*17] vertex heights, Q3
    var cols;           // [32*16] wall cell colour index (mat*8 + shade)
    var cols2;          // [32*8] the same for far, two-cell-wide quads
    var rcv;            // [32] curve per row, Q3
    var robj;           // [32] object on the row: type | (x+1024)<<2
    var rfl;            // [32] floor height, Q3
    var rxl;            // [32] floor left edge, units
    var rxr;            // [32] floor right edge, units
    var rva;            // [32] first floor vertex
    var rvb;            // [32] last floor vertex
    var rfa;            // [32] first floor cell of the strip
    var rfb;            // [32] one past the last floor cell
    var rfc;            // [32] floor colour index
    var pts;            // [25*17] screen points, shared by the quads
    var quads;          // [24*16] persistent polygons over pts
    var quads2;         // [24*8] two cells wide, for strips past the LOD line
    var quads4;         // two cells wide and two rows deep, the half-resolution mesh
    var quads8;         // four cells wide and two rows deep, far LOD for half mesh
    var mWall;          // [9] scratch polygons for a whole wall, mWall[n] spans n cells
    var cols4;          // [32*8] its wall colours, by the strip's near row (even rows)
    var rfa2;           // [32] its floor cells and floor colour, likewise
    var rfb2;
    var rfc2;
    var rowP;
    var rowOff;
    var rowDz;
    var rowL;
    var rowR;
    var pal;            // [(fog*4 + mat)*8 + shade]
    var opal;           // [fog*8 + idx]
    var shipPal;
    var skyCol;
    var skyV;
    var mtnH;
    var starU;
    var starV;
    var baseCol;
    var mLoad = 0;
    var mArm = false;
    var mMaxPace = 3;
    var mPaceOk = 1;

    // ---- scratch polygons
    var mFq;
    var mTri;
    var mQd;
    var mMtn;
    var mEx;
    var mEy;
    var mSx;
    var mSy;

    // ---- ship model
    var shipV;
    var shipF;
    var shipN;
    var mShipBmps;
    var mShipEx;
    var mShipEy;
    var mBoostBmp;      // pre-rendered 28x28 orange boost thruster flare
    var mShipW = 176;
    var mShipH = 140;
    var mShipCy = 46;
    var mShipP = 7099;
    var mNearP = 53248;
    var mSunBmp;
    var mSkyP;          // [10] shared sky/haze horizon points (L/R pairs)
    var mSkyQ;          // [4] 3 sky bands + 1 ground haze quad over mSkyP

    // ---- particles
    var pX;
    var pY;
    var pVx;
    var pVy;
    var pLife;
    var pNext = 0;
    var pUntil = 0;     // mTime after which no particle is alive

    // ---- screen
    var mW = 466;
    var mH = 466;
    var mF = 260;
    var mFPQ = 4259840;

    // ---- per frame render state
    var fCr = 1024;
    var fSr = 0;
    var fPX = 233;
    var fPY = 195;
    var fCamX = 0;
    var fCamY = 0;
    var fZf = 0;
    var mShipSX = 233;
    var mShipSY = 300;

    // ---- world
    var mCamRow = 0;
    var mZf = 0.0;
    var mGenTop = -1;
    var mSeed = 1;
    var mCurveAmp = 44;
    var mSafeRow = 0;
    var mCrysLeft = 0;
    var mLaneX = 0;
    var mLaneDx = 0;
    var mGapCount = 0;

    // ---- game
    var mState = ST_TITLE;
    var mTime = 0;
    var mSpeed = 480.0;
    var mShipX = 0.0;
    var mShipY = 30.0;
    var mVx = 0.0;
    var mBank = 0.0;
    var mCamX = 0.0;
    var mCamY = 76.0;
    var mPitch = 0.0;
    var mHeading = 0.0;
    var mShipRow = 0;
    var mDist = 0.0;
    var mBonus = 0;
    var mScore = 0;
    var mScoreStr = "0";
    var mBest = 0;
    var mNewBest = false;
    var mShield = 3;
    var mEnergy = 0.5;
    var mChain = 0;
    var mMult = 1;
    var mMultStr = "";
    var mDiff = 0.0;
    var mInvuln = 0.0;
    var mFlash = 0.0;
    var mShake = 0.0;
    var mScrape = false;
    var mScrapeT = 0;
    var mDeadT = 0.0;
    var mBoosting = false;
    var mAuto = false;

    // ---- input
    var mBoostT = 0;
    var mNudge = 0.0;
    var mNudgeT = 0;
    var mHold = 0;          // -1 or 1 while a finger rests on that half in a run
    var mRepeatAt = 0;
    var mZones = null;
    var mZonesOn = false;
    var mSoundOn = false;   // every launch starts silent until the speaker is tapped
    var mTilt = false;
    var mAx = 0;
    var mAx0 = 0;
    var mAxBatch = null;
    var mAccelOk = false;
    var mTiltF = 0.0;
    var mVibe = true;
    var mTones = true;
    var mAccNext = 0;   // when the next accelerometer sample is wanted
    var mBatchT = 0;    // when the listener last handed over a batch
    var mBatchNew = false;  // the listener has delivered since the last check
    var mBatchChk = 0;      // batches checked against a read
    var mBatchHit = 0;      // and how many agreed
    var mBatchOk = false;   // steering may use a batch's newest sample
    var mSndTest = 0;
    // How the wrist steers. 0 twist: the compass heading, which is free to
    // read. 1..3 tilt: the accelerometer, with samples this far apart.
    var mTiltRate = 0;
    var mTiltStep = [0, 333, 250, 200];    // ms
    var mTiltNames = ["Twist, smooth", "Tilt, 3 a second", "Tilt, 4 a second", "Tilt, 5 a second"];
    var mAccCost = 110; // what an accelerometer read has been costing, ms
    var mH0 = 0.0;      // the heading that steers straight ahead, radians
    var mHNow = null;   // the heading last read
    var mHPrev = 0.0;   // the heading when the last batch came
    var mHLog = 0;      // lines of heading against accelerometer logged
    // text kept as bitmaps: score, multiplier, two stats lines, four title lines
    var mTxB = new [8];
    var mTxS = new [8];
    var mTxW = [160, 80, 380, 380, 400, 180, 320, 340];
    var mTxOff = false; // no off-screen bitmaps on this device
    var mNoBmp = false; // trace builds: this frame is being dumped, so draw text as text
    var mDigs;          // pre-rendered '0'..'9' score digit bitmaps
    var mDigW;          // pixel width of each digit
    var mDigH = 40;
    var mArcBmps;       // [5] pre-rendered HUD rim arcs: trkL, fillL, bstL, trkR, fillR
    var mArcW = 50;
    var mArcY = 113;
    var mArcH = 240;
    var mShldBmps;      // [4] pre-rendered shield dot bars for 0..3 shields

    // ---- sound
    var mSfx;           // effects, each a ready playTone options dictionary
    var mSfxMs;         // how long each lasts
    var mBars;          // music: eight bars of eight notes
    var mBarOpt;        // the same as playTone options
    var mSndEnd = 0;    // when the effect now playing ends, System timer
    var mSndPri = 0;
    var mBar = 0;
    var mBarT = 0;      // when the current bar started, 0 while the music is off
    var mCut = false;   // an effect cut into the current bar
    var mFanfare = false;
    // sound files
    var mAud = null;    // the same 23 effects as loaded audio resources
    var mAudMs = [780, 360, 340, 440, 1500, 1700, 200, 500, 150, 150];  // crystals are 170
    var mMus = null;    // the music loop, WAV
    var mMusOn = false; // the music is what is playing
    var mMusPos = 0;    // where to pick it up again, ms
    var mMusT = 0;      // System timer at its position 0
    var mPlayT = 0;     // when the last play() call returned
    var mAudSt = 0;     // the playback state the watch last reported
    var mAudErr = 0;
    var mBenchMus = false;

    // ---- which mesh the rows in the ring are lit for
    var mLitHalf = true;
    var mRelit = -1;    // next row to relight after a change, -1 when done

    // ---- pacing
    var mTimers;
    var mTk;
    var mPace = 0;
    var mPaceTarget = 3;
    var mLast = 0;
    var mFrame = 0;
    var mM = 14;
    var mFogEnd = 7168;
    var mCost = 8.0;
    var mIvl = 17.0;
    var mGovN = 0;
    var mUpLock = 0;
    var mShowStats = false;
    var mStatStr = "";
    var mFixedDt = 0;
    var mStop = 0;      // trace builds: cut render() short to cost its stages
    var mPf = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];  // step sky proj fill rest hud gap interval frames accel rows
    var mTEnd = 0;
    var mT1 = 0;
    var mT2 = 0;
    var mT3 = 0;
    var mStat2 = "";

    // ---- options
    var mOpt = OPT_DEF;
    var mDistI = 0;     // view distance: 0 auto, else an index into mDists
    var mDists = [0, 10, 14, 20];
    var mDistNames = ["Auto", "Short", "Medium", "Long"];

    // ---- benchmark
    var mPerf = -1;     // configuration being measured, -1 when idle
    var mPerfN = 0;     // frames into it
    var mPerfStr = "";
    var mBench = 0;
    var mBr = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    var mBg = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    var mPh = ["", "", "", ""];
    var mRes = null;    // result lines, newest run
    var mResPage = 0;
    var mSaveOpt = 0;
    var mSaveDist = 0;
    var mPfNames = ["play", "half", "half wav", "half d10", "no sky", "no hud",
                    "no ship", "no land", "empty", "full"];
    var mPfOpt = [2173, 2685, 2685, 2685, 2684, 2677,
                  2653, 2669, 832, 637];
    var mPfDist = [14, 14, 14, 10, 14, 14,
                   14, 14, 14, 14];
    // the music plays during this row, to see what it costs a frame
    var mPfMus = [0, 0, 1, 0, 0, 0,
                  0, 0, 0, 0];

    function initialize() {
        View.initialize();
        initTables();
        var b = Application.Storage.getValue("best");
        if (b != null) { mBest = b; }
        var t = Application.Storage.getValue("tilt");
        if (t != null) { mTilt = t; }
        t = Application.Storage.getValue("tm");
        if (t != null && t >= 0 && t < 4) { mTiltRate = t; }
        var o = Application.Storage.getValue("opt");
        if (o != null) {
            mOpt = o;
            // options saved by an older build start with what it did not have
            var ov = Application.Storage.getValue("ov");
            if (ov == null) { mOpt |= OPT_HALF | OPT_SOUND | OPT_MUSIC; }
            if (ov == null || ov < 3) { mOpt |= OPT_CULL; }
            if (ov == null || ov < 4) { mOpt |= OPT_WAV; }
            if (ov == null || ov < 5) {
                mOpt &= ~OPT_CULL;
                Application.Storage.setValue("opt", mOpt);
            }
        }
        Application.Storage.setValue("ov", 5);
        o = Application.Storage.getValue("dist");
        if (o != null && o >= 0 && o < 4) { mDistI = o; }
        mShowStats = DIAGNOSTICS && (mOpt & OPT_STATS) != 0;
        if (mDistI != 0) { mM = mDists[mDistI]; }
        mRes = Application.Storage.getValue("perf");
        mLitHalf = (mOpt & OPT_HALF) != 0;
        if (DIAGNOSTICS) {
            var ds = System.getDeviceSettings();
            var fw = ds.firmwareVersion, mv = ds.monkeyVersion;
            System.println("#V 13 opt=" + mOpt + " dist=" + mDistI + " steer=" + mTiltRate + " fw=" + fw[0] + "." + fw[1]
                + " ciq=" + mv[0] + "." + mv[1] + "." + mv[2] + " tones=" + ds.tonesOn
                + " audio=" + (Toybox has :Audio));
        }
        mTxOff = !(Graphics has :createBufferedBitmap);
        // Asking for more timers than a device has is a fatal error, not an
        // exception. The count about to be tried is saved first; if the app
        // died before confirming it, stay at what last worked.
        var tried = Application.Storage.getValue("pt");
        var ok = Application.Storage.getValue("po");
        if (ok != null) { mPaceOk = ok; }
        if (tried != null && tried > mPaceOk) { mMaxPace = mPaceOk; }
    }

    //! One callback may only run so many bytecodes before the watchdog kills
    //! the app (about 250k in the simulator, less on some hardware), and
    //! start-up costs more than that in total. So it is cut into 20 steps of
    //! at most ~15k, one per frame, the same order as a normal frame.
    function loadStep(i) {
        var k;
        if (i == 0) {
            // Every quad holds references to four shared point arrays. A frame
            // rewrites the 2 numbers in each point once and the polygons
            // follow, so drawing a quad costs no array writes at all.
            pts = new [(MAXM + 1) * 17];
            for (k = 0; k < pts.size(); k++) { pts[k] = [0, 0]; }
            mFq = [pts[0], pts[1], pts[18], pts[17]];
        } else if (i == 1) {
            quads = new [MAXM * 16];
            for (k = 0; k < MAXM * 16; k++) {
                var a = (k >> 4) * 17 + (k & 15);
                quads[k] = [pts[a], pts[a + 1], pts[a + 18], pts[a + 17]];
            }
            quads2 = new [MAXM * 8];
            for (k = 0; k < MAXM * 8; k++) {
                var a2 = (k >> 3) * 17 + (k & 7) * 2;
                quads2[k] = [pts[a2], pts[a2 + 2], pts[a2 + 19], pts[a2 + 17]];
            }
        } else if (i == 2) {
            quads4 = new [(MAXM - 1) * 8];
            for (k = 0; k < (MAXM - 1) * 8; k++) {
                var a4 = (k >> 3) * 17 + (k & 7) * 2;
                quads4[k] = [pts[a4], pts[a4 + 2], pts[a4 + 36], pts[a4 + 34]];
            }
            quads8 = new [(MAXM - 1) * 7];
            for (k = 0; k < (MAXM - 1) * 7; k++) {
                var r8 = k / 7;
                var a8 = r8 * 17 + (k - r8 * 7) * 2;
                quads8[k] = [pts[a8], pts[a8 + 4], pts[a8 + 38], pts[a8 + 34]];
            }
            mWall = new [9];
            for (k = 1; k < 9; k++) { mWall[k] = new [k * 2 + 2]; }
            buildBase();
            buildShip();
            buildSound();
        } else if (i < 12) {
            if (i == 3) {
                loadAudioPart(0);
            } else if (i == 4) {
                loadAudioPart(1);
                if (!mTxOff) { buildSunSprite(); }
            }
            if (i < 11) { buildPalettes((i - 3) * 4, (i - 2) * 4); }
            if (!mTxOff && i >= 5 && i <= 10) {
                var sb = (i - 5) * 2;
                buildShipSprite(sb);
                if (sb + 1 < 11) { buildShipSprite(sb + 1); }
            }
            if (i == 11) {
                if (!mTxOff) { buildDigitSprites(); }
                resetWorld();
            }
        } else {
            if (i == 12 && !mTxOff) { buildHudSprites(); }
            for (k = 0; k < 3; k++) { mGenTop++; genRow(mGenTop); }
            if (i == 19) {
                mShipRow = 1;
                mCamY = rfl[0] / 8.0 + 76.0;
                mShipY = rfl[1] / 8.0 + 30.0;
            }
        }
    }

    // ------------------------------------------------------------------ setup

    function initTables() {
        var i;
        sinT = new [256];
        for (i = 0; i < 256; i++) {
            sinT[i] = Math.round(Math.sin(i * Math.PI / 128.0) * 1024).toNumber();
        }
        hts = zeros(32 * 17);
        cols = zeros(32 * 16);
        cols2 = zeros(32 * 8);
        cols4 = zeros(32 * 8);
        rfa2 = zeros(32); rfb2 = zeros(32); rfc2 = zeros(32);
        rcv = zeros(32); robj = zeros(32); rfl = zeros(32);
        rxl = zeros(32); rxr = zeros(32); rva = zeros(32); rvb = zeros(32);
        rfa = zeros(32); rfb = zeros(32); rfc = zeros(32);
        rowP = zeros(MAXM + 2); rowOff = zeros(MAXM + 2); rowDz = zeros(MAXM + 2);
        rowL = zeros(MAXM + 2); rowR = zeros(MAXM + 2);

        mTri = [[0, 0], [0, 0], [0, 0]];
        mQd = [[0, 0], [0, 0], [0, 0], [0, 0]];
        mMtn = new [8];
        for (i = 0; i < 8; i++) { mMtn[i] = [0, 0]; }
        mSkyP = new [8];
        for (i = 0; i < 8; i++) { mSkyP[i] = [0, 0]; }
        mSkyQ = [
            [mSkyP[0], mSkyP[1], mSkyP[3], mSkyP[2]],
            [mSkyP[2], mSkyP[3], mSkyP[5], mSkyP[4]],
            [mSkyP[0], mSkyP[1], mSkyP[7], mSkyP[6]]
        ];
        mEx = zeros(4); mEy = zeros(4);
        mSx = zeros(10); mSy = zeros(10);

        pX = zeros(8); pY = zeros(8); pVx = zeros(8); pVy = zeros(8); pLife = zeros(8);

        mtnH = [12, 20, 9, 26, 38, 22, 14, 30, 18, 8, 16, 34, 42, 24, 11, 19,
                28, 13, 7, 22, 36, 27, 15, 9, 21, 33, 17, 10, 25, 40, 29, 14];
        starU = [-420, -110, 170, 460];
        starV = [180, 195, 165, 185];
        skyV = [0, 46, 122];
        skyCol = [0xFF7C62, 0x9B3582];
        pal = new [32 * 32];
        opal = new [32 * 8];
        shipPal = new [8];
        baseCol = new [32];
    }

    function zeros(n) {
        var a = new [n];
        for (var i = 0; i < n; i++) { a[i] = 0; }
        return a;
    }

    //! Blend two 0xRRGGBB colours, t in 0..256.
    function mix(a, b, t) {
        var r = ((a >> 16) & 255) + (((((b >> 16) & 255) - ((a >> 16) & 255)) * t) >> 8);
        var g = ((a >> 8) & 255) + (((((b >> 8) & 255) - ((a >> 8) & 255)) * t) >> 8);
        var bl = (a & 255) + ((((b & 255) - (a & 255)) * t) >> 8);
        return (r << 16) | (g << 8) | bl;
    }

    function buildBase() {
        // dark, mid, light per material: floor A, floor B, rock, high caps
        var ramps = [0x0C1030, 0x1A2456, 0x2C3E80,
                     0x141A46, 0x26347A, 0x3E56A8,
                     0x0A0E26, 0x1F4E7A, 0x5CD4DE,
                     0x3A2A6A, 0x8C74C0, 0xF4DCFF];
        for (var m = 0; m < 4; m++) {
            for (var s = 0; s < 8; s++) {
                baseCol[m * 8 + s] = (s < 4) ? mix(ramps[m * 3], ramps[m * 3 + 1], s * 64)
                                             : mix(ramps[m * 3 + 1], ramps[m * 3 + 2], (s - 4) * 85);
            }
        }
        for (var i = 0; i < 8; i++) {
            shipPal[i] = mix(0x2A3048, 0xFFFFFF, i * 36);
        }
    }

    function buildPalettes(f0, f1) {
        var fog = 0xB8507C;
        var objc = [0xE8305A, 0xFF8A70, 0x7A1038, 0xECFFF6, 0x5CFFB0, 0x18B078, 0x1090B0, 0xB8F8FF];
        for (var f = f0; f < f1; f++) {
            // Fog thickens faster than distance; level 31 is exactly the haze
            // colour so the far edge of the mesh never shows.
            var amt = (f * f * 256) / 961;
            var oamt = (f * f * f * 256) / 29791;
            for (var i = 0; i < 32; i++) {
                pal[f * 32 + i] = mix(baseCol[i], fog, amt);
            }
            for (var o = 0; o < 8; o++) {
                opal[f * 8 + o] = mix(objc[o], fog, oamt);
            }
        }
    }

    function buildShip() {
        // nose, left tip, right tip, canopy, tail, keel
        shipV = [0.0, 0.0, 58.0,  -38.0, -3.0, -28.0,  38.0, -3.0, -28.0,
                 0.0, 15.0, -4.0,  0.0, 5.0, -20.0,  0.0, -8.0, -12.0];
        shipF = [0, 1, 3,  0, 3, 2,  3, 1, 4,  3, 4, 2,  1, 5, 4,  4, 5, 2,  0, 5, 1,  0, 2, 5];
        shipN = new [24];
        var cx = 0.0, cy = 0.0, cz = 0.0;
        var i;
        for (i = 0; i < 6; i++) {
            cx += shipV[i * 3] / 6; cy += shipV[i * 3 + 1] / 6; cz += shipV[i * 3 + 2] / 6;
        }
        // Wind every face outwards so one screen-space cross product culls it.
        for (i = 0; i < 8; i++) {
            var a = shipF[i * 3] * 3, b = shipF[i * 3 + 1] * 3, c = shipF[i * 3 + 2] * 3;
            var ux = shipV[b] - shipV[a], uy = shipV[b + 1] - shipV[a + 1], uz = shipV[b + 2] - shipV[a + 2];
            var vx = shipV[c] - shipV[a], vy = shipV[c + 1] - shipV[a + 1], vz = shipV[c + 2] - shipV[a + 2];
            var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
            var fx = (shipV[a] + shipV[b] + shipV[c]) / 3 - cx;
            var fy = (shipV[a + 1] + shipV[b + 1] + shipV[c + 1]) / 3 - cy;
            var fz = (shipV[a + 2] + shipV[b + 2] + shipV[c + 2]) / 3 - cz;
            if (nx * fx + ny * fy + nz * fz < 0) {
                var t = shipF[i * 3 + 1];
                shipF[i * 3 + 1] = shipF[i * 3 + 2];
                shipF[i * 3 + 2] = t;
                nx = -nx; ny = -ny; nz = -nz;
            }
            var len = Math.sqrt(nx * nx + ny * ny + nz * nz);
            shipN[i * 3] = nx / len; shipN[i * 3 + 1] = ny / len; shipN[i * 3 + 2] = nz / len;
        }
    }

    function onLayout(dc) {
        mW = dc.getWidth();
        mH = dc.getHeight();
        mF = (mW * 56) / 100;
        mFPQ = mF << 14;
        mShipP = mFPQ / 600;
        mNearP = mFPQ / 80;
        mShipW = ((mW * 38) / 100) & -2;
        mShipH = ((mH * 30) / 100) & -2;
        mShipCy = (mH * 10) / 100;
    }

    function buildHudSprites() {
        var w = mW, h = mH, cx = w / 2, cy = h / 2, r = cx - 9;
        var aw = ((w * 11) / 100) & -2;
        var ay = cy - (r / 2) - 8;
        var ah = r + 16;
        mArcW = aw; mArcY = ay; mArcH = ah;
        try {
            var bmps = new [5];
            var colsA = [0x2A3050, 0x40E0FF, 0xFFE090, 0x2A3050, 0xFF5E8A];
            for (var i = 0; i < 5; i++) {
                var b = Graphics.createBufferedBitmap({:width => aw, :height => ah}).get();
                var bd = b.getDc();
                bd.setColor(0, Graphics.COLOR_TRANSPARENT);
                bd.clear();
                bd.setAntiAlias(true);
                bd.setPenWidth(7);
                bd.setColor(colsA[i], -1);
                if (i < 3) {
                    bd.drawArc(cx, cy - ay, r, Graphics.ARC_CLOCKWISE, 210, 150);
                } else {
                    bd.drawArc(cx - (w - aw), cy - ay, r, Graphics.ARC_COUNTER_CLOCKWISE, 330, 30);
                }
                bmps[i] = b;
            }
            mArcBmps = bmps;
            var sbs = new [4];
            for (var s = 0; s < 4; s++) {
                var sb = Graphics.createBufferedBitmap({:width => 76, :height => 20}).get();
                var sd = sb.getDc();
                sd.setColor(0, Graphics.COLOR_TRANSPARENT);
                sd.clear();
                for (var j = 0; j < 3; j++) {
                    sd.setColor(j < s ? 0x50E8FF : 0x2A3050, 0);
                    sd.fillCircle(38 + (j - 1) * 26, 10, 8);
                }
                sbs[s] = sb;
            }
            mShldBmps = sbs;
        } catch (e) {
            mArcBmps = null;
            mShldBmps = null;
        }
    }

    function buildDigitSprites() {
        try {
            var fh = Graphics.getFontHeight(Graphics.FONT_SMALL);
            mDigH = fh;
            var digs = new [10];
            var dws = new [10];
            var tmp = Graphics.createBufferedBitmap({:width => 48, :height => fh + 4}).get();
            var tdc = tmp.getDc();
            for (var d = 0; d < 10; d++) {
                var s = d.toString();
                var dw = tdc.getTextWidthInPixels(s, Graphics.FONT_SMALL);
                var bw = dw + 4;
                var b = Graphics.createBufferedBitmap({:width => bw, :height => fh + 4}).get();
                var bd = b.getDc();
                bd.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
                bd.clear();
                bd.drawText(bw / 2, (fh + 4) / 2, Graphics.FONT_SMALL, s,
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                digs[d] = b;
                dws[d] = dw;
            }
            mDigs = digs;
            mDigW = dws;
        } catch (e) {
            mDigs = null;
        }
    }

    function onShow() {
        var ds = System.getDeviceSettings();
        mVibe = ds.vibrateOn;
        mTones = ds.tonesOn;
        if (mTimers == null) {
            mTimers = [new Timer.Timer(), new Timer.Timer(), new Timer.Timer()];
            mTk = [0, 0, 0];
        }
        mLast = System.getTimer();
        setPace(mState == ST_PAUSE ? 1 : 3);
        if (mTilt) { accelListen(); }
    }

    // ------------------------------------------------------------------ tilt
    // Sensor.getInfo() reads the accelerometer on the spot, and on the watch
    // one call stalls the app for about 110 ms. Nothing changes that. The
    // benchmark once timed a read under nine sensor setups: the listener at
    // 25 Hz and at 100 Hz, with gyroscope and magnetometer, synchronised, no
    // listener, sensor events on, heart rate on, everything else off, an
    // activity recording. All came out between 104 and 115 ms. The data
    // listener costs nothing to read but hands over one batch a second: the
    // watch refuses a period of 0.1 s, never calls back with a period of 0,
    // allows a single listener, and registering again only restarts its
    // second. Sensor events come once a second too.
    //
    // The compass heading in Activity.getActivityInfo() is the way out. On
    // the watch a call takes 1.4 ms and the heading changes every 20 to 45 ms.
    // So "twist" steers by how far the watch has turned, like a dial, since
    // the run began, and never stalls.
    //
    // "Tilt" steers by the accelerometer. It takes the newest sample of each
    // batch for free and fills the rest of the second with getInfo() reads at
    // even steps after it. The option sets the step.

    function accelListen() {
        try {
            Sensor.unregisterSensorDataListener();
        } catch (e) {
        }
        try {
            Sensor.registerSensorDataListener(method(:onAccel),
                {:period => 1, :accelerometer => {:enabled => true, :sampleRate => 25}});
        } catch (e) {
        }
    }

    //! The compass heading in radians, or null when the watch has none.
    function heading() {
        var ai = Activity.getActivityInfo();
        return (ai != null && (ai has :currentHeading)) ? ai.currentHeading : null;
    }

    //! Twist steering: where the watch points now becomes straight ahead.
    function zeroTwist() {
        var h = heading();
        if (DIAGNOSTICS) { mHNow = h; }
        if (h != null) { mH0 = h; }
        mTiltF = 0.0;
    }

    //! How far apart tilt samples should be, ms: the option's step, or less
    //! when a read has turned out cheap enough to make more often.
    function tiltStep() {
        var stp = mTiltStep[(mTiltRate > 0) ? mTiltRate : 2];
        var c = (mAccCost * 7) >> 1;
        if (c < stp) { stp = (c < 60) ? 60 : c; }
        return stp;
    }

    //! Makes the paid read if one is due. Called at the top of a frame.
    function tiltRead(ta) {
        if (ta < mAccNext) { return; }
        var sb = ta - mBatchT;
        var stp = tiltStep();
        // Samples are wanted every stp ms, counted from the last batch. The
        // one that falls where the next batch is due is left to the batch,
        // which is free.
        if (!mBatchOk || sb <= 1000 - (stp >> 1) || sb >= 1150) {
            readAccel();
            var tc = System.getTimer() - ta;
            if (DIAGNOSTICS && mShowStats) { mPf[9] += tc; }
            mAccCost += (tc - mAccCost) >> 2;
            mAccNext += stp;
            if (mAccNext < ta + tc) { mAccNext = ta + stp; }
        }
    }

    //! The first four batches are each checked against a read made straight
    //! after. Steering only trusts batches once the two have agreed.
    function checkBatch() {
        mBatchNew = false;
        var info = Sensor.getInfo();
        var a = (info has :accel) ? info.accel : null;
        if (a == null || mAxBatch == null) {
            mBatchChk = 9;      // no reads to compare with
            return;
        }
        var d = a[0] - mAxBatch;
        if (d < 0) { d = -d; }
        if (d < 150) { mBatchHit++; }
        mBatchChk++;
        if (DIAGNOSTICS) { System.println("#X batch=" + mAxBatch + " read=" + a[0]); }
        if (mBatchChk == 4) {
            mBatchOk = mBatchHit >= 3;
            if (DIAGNOSTICS) { System.println("#X batch samples " + (mBatchOk ? "used" : "not used")); }
        }
    }

    function onHide() {
        stopTimers();
        lift();
        if (mPerf >= 0) { endPerf(false); }
        if (mTilt) {
            try {
                Sensor.unregisterSensorDataListener();
            } catch (e) {
            }
        }
        if (mAud != null && (mOpt & OPT_WAV) != 0) {
            if (mMusOn) {
                mMusPos = (System.getTimer() - mMusT) % MUS_MS;
                mMusOn = false;
            }
            try {
                Audio.Output.stop();
            } catch (e) {
            }
            mSndEnd = 0;
        } else if (mBarT != 0) {
            // a short blip, which also cuts off the bar of music still playing
            sfx(8, 3);
        }
        if (mState == ST_PLAY) { mState = ST_PAUSE; }
    }

    function onAccel(data) {
        var ad = data.accelerometerData;
        if (ad != null) {
            var xs = ad.x;
            if (xs != null && xs.size() > 0) {
                mAxBatch = xs[xs.size() - 1];
                mBatchNew = true;
                if (DIAGNOSTICS && mTiltRate == 0 && mState == ST_PLAY && mHNow != null && mHLog < 90) {
                    // how the heading and the accelerometer moved over the same
                    // second, to see how the two gestures relate on the wrist
                    mHLog++;
                    System.println("#H h=" + mHNow.format("%.3f") + " dh=" + (mHNow - mHPrev).format("%.3f")
                        + " x=" + mAxBatch + " dx=" + (mAxBatch - xs[0]) + " steer=" + mTiltF.format("%.2f"));
                }
                if (DIAGNOSTICS && mHNow != null) { mHPrev = mHNow; }
                if (mBatchOk) {
                    // as good as a read, and free; the paid reads take their
                    // timing from it
                    mAx = mAxBatch;
                    mBatchT = System.getTimer();
                    mAccNext = mBatchT + tiltStep();
                }
            }
        }
    }

    // ----------------------------------------------------------------- pacing
    // Timers bottom out at 50 ms. Three of them a third of a period apart give
    // a 60 Hz tick. The offsets come from one-shot timers of 50+17 and 50+33 ms
    // armed inside the first timer's callback; each then restarts itself as a
    // 50 ms repeater. (Spinning to wait would trip the watchdog.)

    function stopTimers() {
        if (mTimers != null) {
            for (var i = 0; i < 3; i++) { mTimers[i].stop(); }
        }
        mPace = 0;
        mArm = false;
    }

    function setPace(n) {
        stopTimers();
        if (n > mMaxPace) { n = mMaxPace; }
        mPaceTarget = n;
        mTimers[0].start(method(:tick0), 50, true);
        mPace = 1;
        mArm = n > 1;
    }

    function paceUp() {
        mPace++;
        if (mPace > mPaceOk) {
            mPaceOk = mPace;
            Application.Storage.setValue("po", mPace);
        }
    }

    function tick0() as Void {
        mTk[0] = System.getTimer();
        if (mArm) {
            mArm = false;
            if (mPaceTarget > mPaceOk) { Application.Storage.setValue("pt", mPaceTarget); }
            if (mPaceTarget == 2) {
                mTimers[1].start(method(:arm1), 75, false);
            } else {
                mTimers[1].start(method(:arm1), 67, false);
                mTimers[2].start(method(:arm2), 83, false);
            }
        }
        WatchUi.requestUpdate();
    }

    function arm1() as Void {
        mTimers[1].start(method(:tick1), 50, true);
        paceUp();
        tick1();
    }

    function arm2() as Void {
        mTimers[2].start(method(:tick2), 50, true);
        paceUp();
        tick2();
    }

    function tick1() as Void { mTk[1] = System.getTimer(); WatchUi.requestUpdate(); }
    function tick2() as Void { mTk[2] = System.getTimer(); WatchUi.requestUpdate(); }

    function govern(cost, dtms) {
        mCost += (cost - mCost) * 0.1;
        mIvl += (dtms - mIvl) * 0.1;
        mGovN++;
        if (mGovN < 30) { return; }
        mGovN = 0;
        if (mShowStats) {
            mStatStr = (1000.0 / mIvl).format("%d") + "fps " + mCost.format("%d") + "ms d" + mM + " t" + mPace;
        }
        if (mState == ST_PAUSE || mFixedDt != 0) { return; }
        var c = mCost;
        var n = mPaceTarget;

        // Draw distance: give rows back below 30 fps, take them at 60 with
        // room to spare, leave it alone in between.
        if (mDistI != 0) {
            mM = mDists[mDistI];
        } else if (c > 26.0) {
            if (mM > 10) { mM -= 2; }
        } else if (c < 14.0 && mM < MAXM) {
            mM++;
        }

        // The tick rate stays at the maximum whatever a frame costs: a slow
        // frame then starts on the first tick after it ends, at most 17 ms
        // late, instead of waiting out a whole 50 ms period.
        if (n > 1 && mPace == n && c < 25.0 / n) {
            // Re-space the timers if their phases have drifted together.
            var d = (mTk[1] - mTk[0]) % 50;
            if (d < 0) { d += 50; }
            d -= 50 / n;
            if (d > 9 || d < -9) { setPace(n); }
        }
    }

    // ------------------------------------------------------------------ world

    function rnd(n) {
        mSeed = (mSeed * 75 + 74) % 65537;
        return mSeed % n;
    }

    function resetWorld() {
        mCamRow = 0; mZf = 0.0; mGenTop = -1;
        mSeed = 4242;
        mCurveAmp = 44;
        mSafeRow = 5;
        mCrysLeft = 0; mGapCount = 2;
        resetRun();
        mSpeed = 480.0;
    }

    function resetRun() {
        mDist = 0.0; mBonus = 0; mScore = 0; mScoreStr = "0";
        mShield = 3; mEnergy = 0.5; mChain = 0; mMult = 1; mMultStr = ""; mDiff = 0.0;
        mInvuln = 0.0; mFlash = 0.0; mShake = 0.0; mScrape = false; mDeadT = 0.0;
        mNewBest = false; mFanfare = false; mBoostT = 0; mNudgeT = 0; mTiltF = 0.0;
        lift();
        for (var i = 0; i < 8; i++) { pLife[i] = 0; }
        pUntil = 0;
    }

    //! Build vertex row r, then light the strip between r-1 and r.
    function genRow(r) {
        var s = sinT, h = hts;
        var ri = r & 31;
        var hb = ri * 17;
        var fl = ((s[(r * 7) & 255] * 50) >> 10) + ((s[(r * 17 + 40) & 255] * 22) >> 10);
        var cx = ((s[(r * 4 + 90) & 255] * 70) >> 10) + ((s[(r * 9) & 255] * 40) >> 10);
        var hw = 190 + ((s[(r * 5 + 17) & 255] * 50) >> 10);
        var wk = 800 + ((s[(r * 12 + 128) & 255] * 320) >> 10);
        var fl8 = fl * 8;
        // Floor edges snap to even columns so the far, half-resolution strips
        // line up with them exactly.
        var va = ((cx - hw + 639) >> 7) << 1;
        var vb = ((cx + hw + 512) >> 7) << 1;
        if (vb - va < 4) {
            if (cx > (va + vb) * 32 - 512) { vb += 2; } else { va -= 2; }
        }
        var x = -512;
        var c, d, y, n;
        var stepC = mLitHalf ? 2 : 1;
        var stepX = mLitHalf ? 128 : 64;
        for (c = 0; c < 17; c += stepC) {
            if (c >= va && c <= vb) {
                y = fl8;
            } else {
                d = x - cx;
                if (d < 0) { d = -d; }
                d -= hw;
                if (d < 20) { d = 20; }
                y = (d < 64) ? ((d * 9) >> 2) : (144 + (((d - 64) * 7) >> 3));
                n = (s[(c * 53 + r * 29) & 255] * (24 + (d >> 2))) >> 10;
                n += (s[(c * 91 - r * 17 + 60) & 255] * 20) >> 10;
                n += (s[((c * 197 + r * 83) * 131) & 255] * 12) >> 10;
                y = ((y * wk) >> 10) + n;
                if (y < 12) { y = 12; }
                y = (fl + y) * 8;
            }
            h[hb + c] = y;
            x += stepX;
        }
        rfl[ri] = fl8;
        rva[ri] = va; rvb[ri] = vb;
        rxl[ri] = va * 64 - 512; rxr[ri] = vb * 64 - 512;
        rcv[ri] = ((s[(r * 4) & 255] * mCurveAmp) >> 10) + ((s[(r * 9 + 50) & 255] * mCurveAmp) >> 12);
        lightRow(r);
        placeObj(r, ri);
    }

    //! Floor extents and slope lighting of the strips that end on row r.
    //! Only the mesh in use is lit, the full one or the half one (mLitHalf):
    //! the lighting is most of what a new row costs. Changing meshes relights
    //! the rows on screen, a few a frame, from onUpdate().
    function lightRow(r) {
        var h = hts;
        var ri = r & 31;
        var hb = ri * 17;
        var va = rva[ri], vb = rvb[ri], fl8 = rfl[ri];
        var c;
        if (r > 0) {
            var rp = (r - 1) & 31;
            var hp = rp * 17, cb = rp * 16;
            var fa = rva[rp], fb = rvb[rp];
            if (va > fa) { fa = va; }
            if (vb < fb) { fb = vb; }
            if (fb < fa) { fb = fa; }
            rfa[rp] = fa; rfb[rp] = fb;
            var flp = rfl[rp];
            var sh = 3 + (((fl8 - flp) * 3) >> 7);
            if (sh < 1) { sh = 1; } else if (sh > 6) { sh = 6; }
            rfc[rp] = ((r - 1) & 1) * 8 + sh;
            var top = ((fl8 + flp) >> 1) + 2720;
            var h00, h01, h10, h11;
            if (!mLitHalf) {
                var cls = cols, cls2 = cols2;
                // Fill odd columns if this row was generated while mLitHalf was on
                for (c = 1; c < 16; c += 2) {
                    if (h[hb + c] == 0) { h[hb + c] = (h[hb + c - 1] + h[hb + c + 1]) >> 1; }
                    if (h[hp + c] == 0) { h[hp + c] = (h[hp + c - 1] + h[hp + c + 1]) >> 1; }
                }
                for (c = 0; c < 16; c++) {
                    if (c == fa) {
                        c = fb;
                        if (c >= 16) { break; }
                    }
                    h00 = h[hp + c]; h01 = h[hp + c + 1]; h10 = h[hb + c]; h11 = h[hb + c + 1];
                    // Slope lighting: sun from the left and a little behind.
                    sh = 4 + (((h01 + h11 - h00 - h10) * 3) >> 11) + (((h10 + h11 - h00 - h01) * 3) >> 11);
                    if (sh < 0) { sh = 0; } else if (sh > 7) { sh = 7; }
                    cls[cb + c] = ((((h00 + h01 + h10 + h11) >> 2) > top) ? 24 : 16) + sh;
                }
                cb = rp * 8;
                for (c = 0; c < 16; c += 2) {
                    if (c == fa) {
                        c = fb;
                        if (c >= 16) { break; }
                    }
                    h00 = h[hp + c]; h01 = h[hp + c + 2]; h10 = h[hb + c]; h11 = h[hb + c + 2];
                    sh = 4 + (((h01 + h11 - h00 - h10) * 3) >> 12) + (((h10 + h11 - h00 - h01) * 3) >> 11);
                    if (sh < 0) { sh = 0; } else if (sh > 7) { sh = 7; }
                    cls2[cb + (c >> 1)] = ((((h00 + h01 + h10 + h11) >> 2) > top) ? 24 : 16) + sh;
                }
            }
            if (mLitHalf && r > 1 && (r & 1) == 0) {
                // The half-resolution mesh has one strip from r-2 to r. Its
                // floor is the columns clear on all three rows, and it is lit
                // from the two rows it actually draws.
                var rq = (r - 2) & 31;
                hp = rq * 17;
                fa = rfa[rq]; fb = rfb[rq];
                if (va > fa) { fa = va; }
                if (vb < fb) { fb = vb; }
                if (fb < fa) { fb = fa; }
                rfa2[rq] = fa; rfb2[rq] = fb;
                flp = rfl[rq];
                sh = 3 + (((fl8 - flp) * 3) >> 8);
                if (sh < 1) { sh = 1; } else if (sh > 6) { sh = 6; }
                rfc2[rq] = ((r >> 1) & 1) * 8 + sh;
                top = ((fl8 + flp) >> 1) + 2720;
                cb = rq * 8;
                var cls4 = cols4;
                for (c = 0; c < 16; c += 2) {
                    if (c == fa) {
                        c = fb;
                        if (c >= 16) { break; }
                    }
                    h00 = h[hp + c]; h01 = h[hp + c + 2]; h10 = h[hb + c]; h11 = h[hb + c + 2];
                    sh = 4 + (((h01 + h11 - h00 - h10) * 3) >> 12) + (((h10 + h11 - h00 - h01) * 3) >> 12);
                    if (sh < 0) { sh = 0; } else if (sh > 7) { sh = 7; }
                    cls4[cb + (c >> 1)] = ((((h00 + h01 + h10 + h11) >> 2) > top) ? 24 : 16) + sh;
                }
            }
        }
    }

    function placeObj(r, ri) {
        robj[ri] = 0;
        if (r < mSafeRow) { return; }
        var xl = rxl[ri] + 36, xr = rxr[ri] - 36;
        if (xr - xl < 70) { return; }
        var x;
        if (mCrysLeft > 0) {
            mLaneX += mLaneDx;
            if (mLaneX < xl) { mLaneX = xl; mLaneDx = -mLaneDx; }
            if (mLaneX > xr) { mLaneX = xr; mLaneDx = -mLaneDx; }
            robj[ri] = 2 | ((mLaneX + 1024) << 2);
            mCrysLeft--;
            return;
        }
        mGapCount--;
        if (mGapCount > 0) { return; }
        mGapCount = 3 - (mDiff * 1.6).toNumber() + rnd(2);
        var t = rnd(100);
        x = xl + rnd(xr - xl);
        if (t < 30) {
            mCrysLeft = 3 + rnd(4);
            mLaneX = x;
            mLaneDx = rnd(61) - 30;
        } else if (t < 39) {
            robj[ri] = 3 | ((x + 1024) << 2);
        } else {
            robj[ri] = 1 | ((x + 1024) << 2);
        }
    }

    // ------------------------------------------------------------------ input

    //! UP and DOWN step once per press. Holding them is not a control: on the
    //! fenix 9 Pro a held UP opens the menu and a held DOWN the user's shortcut.
    function keySteer(dir) {
        if (mState == ST_RES) { pageResults(dir); return; }
        if (mState == ST_PLAY && mPerf < 0) { stepSide(dir); }
    }

    function action() {
        if (mPerf >= 0) { return; }
        if (mState == ST_RES) { pageResults(1); return; }
        if (mState == ST_TITLE) { startGame(); }
        else if (mState == ST_PLAY) { mBoostT = BOOST_TAP_MS; }
        else if (mState == ST_PAUSE) { resume(); }
        else if (mState == ST_DEAD && mDeadT > 1.2) { startGame(); }
    }

    //! In a run the whole screen steers: a press on either half is one step.
    function press(x, y) {
        if (mPerf >= 0) { return; }
        if (mState == ST_PLAY) { stepSide(sideOf(x)); return; }
        if (tapSpeaker(x, y)) { return; }
        action();
    }

    function sideOf(x) {
        return (x < mW / 2) ? -1 : 1;
    }

    //! A finger resting on one half steps at once, then again every
    //! STEP_REPEAT_MS until it lifts. @return false outside a run
    function finger(side) {
        if (mState != ST_PLAY || mPerf >= 0) { return false; }
        if (side != mHold) {
            mHold = side;
            stepSide(side);
        }
        return true;
    }

    function lift() {
        mHold = 0;
    }

    function stepSide(side) {
        mNudge = side.toFloat();
        mNudgeT = STEP_MS;
        mRepeatAt = mTime + STEP_REPEAT_MS;
    }

    //! Two invisible halves hear a finger land, which no other touch event
    //! reports. Only in a run, so taps reach the title, pause and menus.
    function syncZones() {
        var on = mState == ST_PLAY && mPerf < 0;
        if (on == mZonesOn) { return; }
        mZonesOn = on;
        if (on && mZones == null) {
            var half = mW / 2;
            mZones = [
                new WatchUi.Selectable({:identifier => -1, :locX => 0, :locY => 0, :width => half, :height => mH}),
                new WatchUi.Selectable({:identifier => 1, :locX => half, :locY => 0, :width => mW - half, :height => mH})
            ];
        }
        setLayout(on ? mZones : []);
        if (!on) { lift(); }
    }

    function speakerAt() {
        if (mState == ST_TITLE && mPerf < 0) { return [mW / 2, (mH * 8) / 100]; }
        if (mState == ST_PAUSE) { return [mW / 2, (mH * 80) / 100]; }
        return null;
    }

    function soundIsOn() {
        return mSoundOn && (mOpt & OPT_SOUND) != 0;
    }

    //! Turns sound on for this launch only. The saved Sound option chooses
    //! what plays once it is on, so tapping a crossed-out speaker switches it on too.
    function tapSpeaker(x, y) {
        var p = speakerAt();
        if (p == null || (p[0] - x).abs() > 40 || (p[1] - y).abs() > 40) { return false; }
        if (soundIsOn()) {
            mSoundOn = false;
        } else {
            mSoundOn = true;
            if ((mOpt & OPT_SOUND) == 0) { setOpt(OPT_SOUND, true); }
        }
        WatchUi.requestUpdate();
        return true;
    }

    function drawSpeaker(dc) {
        var p = speakerAt();
        if (p == null) { return; }
        var x = p[0], y = p[1];
        var on = soundIsOn();
        dc.setColor(0x0A0620, -1);
        dc.fillCircle(x, y, 25);
        dc.setColor(on ? 0x5CFFB0 : 0xFFC890, -1);
        dc.setPenWidth(2);
        dc.drawCircle(x, y, 25);
        dc.fillPolygon([[x - 15, y - 5], [x - 9, y - 5], [x - 1, y - 12], [x - 1, y + 12], [x - 9, y + 5], [x - 15, y + 5]]);
        dc.setPenWidth(3);
        if (on) {
            dc.drawArc(x - 1, y, 9, Graphics.ARC_COUNTER_CLOCKWISE, 318, 42);
            dc.drawArc(x - 1, y, 16, Graphics.ARC_COUNTER_CLOCKWISE, 318, 42);
        } else {
            dc.drawLine(x + 5, y - 5, x + 15, y + 5);
            dc.drawLine(x + 5, y + 5, x + 15, y - 5);
        }
        dc.setPenWidth(1);
    }

    //! @return true when the press was consumed
    function back(fromKey) {
        if (mPerf >= 0) {
            endPerf(false);
            return true;
        }
        if (mState == ST_RES) {
            mState = ST_TITLE;
            setPace(3);
            return true;
        }
        if (mState == ST_PLAY) {
            if (fromKey) {
                mState = ST_PAUSE;
                lift();
                setPace(1);
                sfx(8, 2);
            }
            return true;
        }
        if (mState == ST_PAUSE || mState == ST_DEAD) {
            mState = ST_TITLE;
            resetRun();
            setPace(3);
            return true;
        }
        return false;
    }

    // ---------------------------------------------------------------- options

    function optOn(bit) {
        return (mOpt & bit) != 0;
    }

    function setOpt(bit, on) {
        mOpt = on ? (mOpt | bit) : (mOpt & ~bit);
        mShowStats = DIAGNOSTICS && (mOpt & OPT_STATS) != 0;
        mStatStr = "";
        Application.Storage.setValue("opt", mOpt);
    }

    function setTilt(on) {
        mTilt = on;
        Application.Storage.setValue("tilt", on);
        if (on && mState == ST_PAUSE) { zeroWrist(); }
    }

    function cycleTilt() {
        mTiltRate = (mTiltRate + 1) & 3;
        Application.Storage.setValue("tm", mTiltRate);
        if (mTilt) {
            if (mTiltRate == 0) { zeroTwist(); } else { mAx0 = mAx; mTiltF = 0.0; }
        }
        return mTiltNames[mTiltRate];
    }

    function cycleDist() {
        mDistI = (mDistI + 1) & 3;
        if (mDistI != 0) { mM = mDists[mDistI]; }
        Application.Storage.setValue("dist", mDistI);
        return mDistNames[mDistI];
    }

    function buildMenu() {
        var m = new WatchUi.Menu2({:title => "Options"});
        m.addItem(new WatchUi.ToggleMenuItem("Half-res mesh", "A third of the polygons", OPT_HALF, optOn(OPT_HALF), null));
        m.addItem(new WatchUi.ToggleMenuItem("Sound", "Effects", OPT_SOUND, optOn(OPT_SOUND), null));
        if (mAud != null) {
            m.addItem(new WatchUi.ToggleMenuItem("Sound files", "Off: tone beeps", OPT_WAV, optOn(OPT_WAV), null));
        } else {
            m.addItem(new WatchUi.MenuItem("Sound files", "Need watch software 6.48", 2006, null));
        }
        m.addItem(new WatchUi.MenuItem("Sound test", mTones ? "Press: three kinds" : "Watch tones are off", 2005, null));
        m.addItem(new WatchUi.ToggleMenuItem("Back-face cull", "Half mesh: skip hidden walls", OPT_CULL, optOn(OPT_CULL), null));
        m.addItem(new WatchUi.ToggleMenuItem("Flat walls", "Half mesh: one polygon a wall", OPT_FLAT, optOn(OPT_FLAT), null));
        m.addItem(new WatchUi.ToggleMenuItem("Music", "Needs sound", OPT_MUSIC, optOn(OPT_MUSIC), null));
        if (mAud != null) {
            m.addItem(new WatchUi.ToggleMenuItem("Beeps over music", "Small effects as tones", OPT_BEEP, optOn(OPT_BEEP), null));
        }
        m.addItem(new WatchUi.ToggleMenuItem("Sky", "Bands, sun, stars, range", OPT_SKY, optOn(OPT_SKY), null));
        m.addItem(new WatchUi.ToggleMenuItem("Edge lights", "Two more sprites a row", OPT_LIGHTS, optOn(OPT_LIGHTS), null));
        m.addItem(new WatchUi.ToggleMenuItem("Coarse walls", "Half the wall polygons", OPT_COARSE, optOn(OPT_COARSE), null));
        m.addItem(new WatchUi.ToggleMenuItem("Smooth HUD", "Antialiased arcs", OPT_AA, optOn(OPT_AA), null));
        m.addItem(new WatchUi.MenuItem("View distance", mDistNames[mDistI], 2001, null));
        m.addItem(new WatchUi.ToggleMenuItem("Frame chaining", "Ask for the next frame early", OPT_CHAIN, optOn(OPT_CHAIN), null));
        if (DIAGNOSTICS) {
            m.addItem(new WatchUi.ToggleMenuItem("Stats", "fps and stage times", OPT_STATS, optOn(OPT_STATS), null));
        }
        m.addItem(new WatchUi.ToggleMenuItem("Wrist steer", null, 2002, mTilt, null));
        m.addItem(new WatchUi.MenuItem("Wrist mode", mTiltNames[mTiltRate], 2007, null));
        m.addItem(new WatchUi.MenuItem("Run benchmark", "About a minute", 2003, null));
        m.addItem(new WatchUi.MenuItem("Last results", (mRes == null) ? "None yet" : null, 2004, null));
        return m;
    }

    function openMenu() {
        if (mLoad < 20 || mPerf >= 0) { return; }
        // a touch that lands on a Selectable sends no tap, so the menu would hear none
        mZonesOn = false;
        setLayout([]);
        lift();
        WatchUi.pushView(buildMenu(), new RiftMenuDelegate(self), WatchUi.SLIDE_UP);
    }

    // -------------------------------------------------------------- benchmark
    // Rebuilds the same world every time and times the raw-cost stages in
    // bench(). Then it flies 30 fixed steps into the world, freezes the scene
    // and renders it under each configuration in turn, so every row of the
    // result differs from "half" by exactly one switch.

    function startPerf() {
        if (mLoad < 20 || mPerf >= 0) { return; }
        mSaveOpt = mOpt;
        mSaveDist = mDistI;
        mDistI = 0;
        mRes = [];
        mPerf = 0;
        mPerfN = 0;
        mBench = 0;
        mShipX = 0.0; mVx = 0.0; mBank = 0.0; mCamX = 0.0; mPitch = 0.0; mHeading = 0.0;
        mTime = 0; mLaneX = 0; mLaneDx = 0;
        lift();
        mLoad = 11;         // load steps 11..19 rebuild the world from its seed
        if (mPace != 0) { setPace(3); }
    }

    //! A screen that times out stops the frames, and the benchmark with them.
    function awake() {
        try {
            Attention.backlight(true);
        } catch (e) {
        }
    }

    function perfConfig(i) {
        awake();
        // one row runs with the music playing, to see what it costs a frame
        if (mAud != null && (mSaveOpt & OPT_SOUND) != 0) {
            var mu = mPfMus[i];
            try {
                if (mu != 0) {
                    Audio.Output.play(mMus, 0);
                    mBenchMus = true;
                } else if (mBenchMus) {
                    Audio.Output.stop();
                    mBenchMus = false;
                }
            } catch (e) {
            }
        }
        mOpt = mPfOpt[i];
        mM = mPfDist[i];
        mPerfStr = "BENCH " + (i + 1) + "/" + (mPfNames.size() + 1) + " " + mPfNames[i];
        mPerfN = 0;
    }

    function perfBegin() {
        resetRun();
        mState = ST_PLAY;
        mAuto = true;
        mFixedDt = 33;
        perfConfig(0);
    }

    function fmt10(v) {
        return (v / 10) + "." + (v % 10);
    }

    //! Called once a frame while a configuration runs.
    function perfTick() {
        var pf = mPf, i;
        var warm = (mPerf == 0) ? 30 : 3;
        mPerfN++;
        if (mPerfN == warm) {
            for (i = 0; i < 11; i++) { pf[i] = 0; }
            return;
        }
        if (mPerfN < warm + 40) { return; }
        var iv = pf[7];
        if (DIAGNOSTICS) {
            System.println("#R " + mPerf + " " + mPfNames[mPerf] + " iv=" + iv + " step=" + pf[0] + " gen=" + pf[10] + " sky=" + pf[1]
                + " proj=" + pf[2] + " land=" + pf[3] + " rest=" + pf[4] + " hud=" + pf[5] + " gap=" + pf[6]
                + " (ms per 40 frames)");
        }
        mRes.add(mPfNames[mPerf] + " " + fmt10(iv / 4) + "ms " + ((iv > 0) ? (40000 / iv) : 999) + "fps");
        if (mPerf == 1) {
            // where a frame of the frozen base scene goes, in ms
            mPh[0] = "sky " + fmt10(pf[1] / 4) + " proj " + fmt10(pf[2] / 4);
            mPh[1] = "land " + fmt10(pf[3] / 4) + " rest " + fmt10(pf[4] / 4);
            mPh[2] = "hud " + fmt10(pf[5] / 4) + " gap " + fmt10(pf[6] / 4);
        } else if (mPerf == 0) {
            mPh[3] = "step " + fmt10(pf[0] / 4);
        }
        for (i = 0; i < 11; i++) { pf[i] = 0; }
        mPerf++;
        if (mPerf < mPfNames.size()) { perfConfig(mPerf); }
    }

    //! Every configuration has run: add the breakdown and the raw costs.
    function perfDone() {
        var b = mBr, g = mBg, i;
        for (i = 0; i < 4; i++) { mRes.add(mPh[i]); }
        // time in the callback + wait before the next one, in ms
        mRes.add("vm " + b[0] + "+" + g[0] + " vtx " + b[1] + "+" + g[1]);
        mRes.add("rect " + b[2] + "+" + g[2] + " poly " + b[3] + "+" + g[3]);
        mRes.add("small " + b[4] + "+" + g[4] + " med " + b[5] + "+" + g[5]);
        mRes.add("text " + b[6] + "+" + g[6] + " arc " + b[7] + "+" + g[7]);
        mRes.add("tone " + b[8] + "+" + g[8] + " setc " + b[9] + "+" + g[9]);
        mRes.add("quad200 " + b[10] + "+" + g[10] + " rect200 " + b[14] + "+" + g[14]);
        mRes.add("tri " + b[11] + "+" + g[11] + " quad " + b[12] + "+" + g[12]);
        mRes.add("gon12 " + b[13] + "+" + g[13] + " circ " + b[16] + "+" + g[16]);
        mRes.add("line100 " + b[15] + "+" + g[15] + " accel4 " + b[17] + "+" + g[17]);
        mRes.add("vibe2 " + b[18] + "+" + g[18] + " rows4 " + b[19] + "+" + g[19]);
        mRes.add("ship4 " + b[20] + "+" + g[20] + " hud4 " + b[21] + "+" + g[21]);
        mRes.add("bmp20 " + b[22] + "+" + g[22] + " step8 " + b[23] + "+" + g[23]);
        mRes.add("wav4 " + b[24] + "+" + g[24] + " seek " + b[25] + "+" + g[25]);
        mRes.add("poll10 " + b[26] + "+" + g[26] + " head10 " + b[27] + "+" + g[27]);
        endPerf(true);
    }

    function endPerf(done) {
        if (mBenchMus) {
            mBenchMus = false;
            try {
                Audio.Output.stop();
            } catch (e) {
            }
        }
        mPerf = -1;
        mOpt = mSaveOpt;
        mDistI = mSaveDist;
        mM = (mDistI != 0) ? mDists[mDistI] : 14;
        mFixedDt = 0;
        mAuto = false;
        mLast = System.getTimer();
        resetRun();
        if (done) {
            Application.Storage.setValue("perf", mRes);
            if (DIAGNOSTICS) { System.println("#DONE"); }
            showResults();
        } else {
            mRes = Application.Storage.getValue("perf");
            mState = ST_TITLE;
        }
    }

    function showResults() {
        if (mRes == null || mLoad < 20) { return; }
        mResPage = 0;
        mState = ST_RES;
        if (mPace != 0) { setPace(1); }
    }

    function pageResults(dir) {
        var n = (mRes.size() + 6) / 7;
        mResPage = (mResPage + dir + n) % n;
    }

    function drawResults(dc) {
        var ctr = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var cx = mW / 2, cy = mH / 2, r = mRes;
        var n = (r.size() + 6) / 7;
        dc.setColor(0x9FE8FF, 0x120A34);
        dc.clear();
        dc.drawText(cx, cy - 172, Graphics.FONT_XTINY, "BENCH " + (mResPage + 1) + "/" + n, ctr);
        dc.drawText(cx, cy + 172, Graphics.FONT_XTINY, "UP DOWN  BACK", ctr);
        dc.setColor(0xFFFFFF, -1);
        var i0 = mResPage * 7;
        for (var i = 0; i < 7 && i0 + i < r.size(); i++) {
            dc.drawText(cx, cy + (i - 3) * 40, Graphics.FONT_XTINY, r[i0 + i], ctr);
        }
    }

    function resume() {
        sfx(9, 2);
        mState = ST_PLAY;
        // the arm has moved while the game was paused
        if (mTilt && mTiltRate == 0) { zeroTwist(); }
        mLast = System.getTimer();
        lift();
        setPace(3);
    }

    //! A run starts wherever the title fly-by happens to be: clear a runway
    //! of what is already generated and keep going. No terrain is rebuilt.
    function startGame() {
        if (mLoad < 20) { return; }
        resetRun();
        if (mFixedDt == 0) { mSeed = ((mSeed ^ System.getTimer()) & 0x7FFF) + 1; }
        mSafeRow = mCamRow + 10;
        for (var r = mCamRow; r < mSafeRow; r++) { robj[r & 31] = 0; }
        mCrysLeft = 0; mGapCount = 1;
        sfx(0, 2);
        mMusPos = 0;
        mState = ST_PLAY;
        if (mTilt) { zeroWrist(); }
        if (mPaceTarget < 3 && mUpLock == 0) { setPace(3); }
    }

    function zeroWrist() as Void {
        if (mTiltRate == 0) {
            zeroTwist();
        } else {
            readAccel();
            mAx0 = mAx;
            mTiltF = 0.0;
        }
    }

    function readAccel() {
        var info = Sensor.getInfo();
        var a = (info has :accel) ? info.accel : null;
        if (a != null) {
            mAx = a[0];
            mAccelOk = true;
        } else if (mAxBatch != null) {
            mAx = mAxBatch;
            mAccelOk = true;
        }
    }

    function buzz(duty, ms) {
        if (mVibe && (Attention has :vibrate)) {
            Attention.vibrate([new Attention.VibeProfile(duty, ms)]);
        }
    }

    // ------------------------------------------------------------------ sound
    // The watch has one tone generator, so every sound is a list of notes,
    // (frequency, milliseconds). Each list is built once and kept as the
    // options dictionary playTone takes, so playing one allocates nothing.

    function tones(a) {
        var n = a.size() / 2;
        var t = new [n];
        for (var i = 0; i < n; i++) { t[i] = new Attention.ToneProfile(a[i * 2], a[i * 2 + 1]); }
        return t;
    }

    function buildSound() {
        if (!(Attention has :ToneProfile)) { return; }
        var i, j;
        var fx = [
            [523, 70, 659, 70, 784, 70, 1047, 70, 1319, 70, 1568, 160],           // 0 run starts
            [600, 30, 800, 30, 1000, 30, 1300, 30, 1700, 30, 2200, 30, 2900, 70], // 1 boost pad
            [1568, 50, 2093, 50, 2637, 50, 3136, 110],                            // 2 multiplier up
            [1200, 40, 700, 50, 400, 60, 250, 100],                               // 3 hit
            [1400, 60, 1100, 60, 880, 70, 700, 70, 560, 80, 440, 90, 350, 100,
             280, 120, 220, 160, 180, 260],                                       // 4 wrecked
            [1047, 90, 1319, 90, 1568, 90, 2093, 180, 1568, 90, 2093, 320],       // 5 new best
            [220, 35, 180, 35],                                                   // 6 scrape
            [400, 25, 600, 25, 900, 25, 1300, 40],                                // 7 boost
            [880, 40, 660, 70],                                                   // 8 pause
            [660, 40, 880, 70]                                                    // 9 resume
        ];
        // 10..22 crystals: each one in a chain is a step further up the scale
        var sc = [784, 880, 1047, 1175, 1319, 1568, 1760, 2093, 2349, 2637, 3136, 3520, 4186];
        mSfx = new [23];
        mSfxMs = new [23];
        for (i = 0; i < 23; i++) {
            var a = (i < 10) ? fx[i] : [sc[i - 10], 35, (sc[i - 10] * 3) / 2, 70];
            var ms = 0;
            for (j = 1; j < a.size(); j += 2) { ms += a[j]; }
            mSfx[i] = {:toneProfile => tones(a)};
            mSfxMs[i] = ms;
        }
        // Music: A minor, F, C, G, an arpeggio through each and then a tune
        // over the same four. Eight notes a bar at 125 ms. The last note of a
        // bar runs long, so a bar that starts a frame late leaves no hole.
        var mu = [440, 659, 880, 1047, 1319, 1047, 880, 659,
                  349, 523, 698, 880, 1047, 880, 698, 523,
                  523, 659, 784, 1047, 1319, 1047, 784, 659,
                  392, 587, 784, 988, 1175, 988, 784, 587,
                  440, 1319, 1319, 1175, 440, 1047, 1175, 1319,
                  349, 1047, 1047, 880, 349, 880, 1047, 1397,
                  523, 1568, 1568, 1319, 523, 1319, 1175, 1047,
                  392, 1175, 1175, 988, 392, 988, 1175, 1568];
        mBars = new [8];
        mBarOpt = new [8];
        for (i = 0; i < 8; i++) {
            var b = new [8];
            for (j = 0; j < 8; j++) { b[j] = new Attention.ToneProfile(mu[i * 8 + j], (j < 7) ? 125 : 280); }
            mBars[i] = b;
            mBarOpt[i] = {:toneProfile => b};
        }
    }

    // Sound files. The Audio module (API 6) plays one source at a time: the
    // effects and a 16 s music loop, all WAV. On the watch a play() call
    // blocks for 20 to 80 ms, up to a whole frame, and music as Opus slowed
    // every frame more than WAV does. So only the big moments (start, hit, wrecked,
    // new best, pause) play as files. An effect has to stop the music to be
    // heard, and the music picks up where it left off once it is over. The
    // small effects (crystals, pads, boost) can go out as tones on top.

    function loadAudioPart(part) {
        if (!(Toybox has :Audio) || !(Audio has :Output)) { return; }
        try {
            var ids = [Rez.Audios.start, Rez.Audios.pad, Rez.Audios.mult, Rez.Audios.hit, Rez.Audios.wrecked,
                       Rez.Audios.best, Rez.Audios.scrape, Rez.Audios.boost, Rez.Audios.pause, Rez.Audios.resume,
                       Rez.Audios.crys0, Rez.Audios.crys1, Rez.Audios.crys2, Rez.Audios.crys3, Rez.Audios.crys4,
                       Rez.Audios.crys5, Rez.Audios.crys6, Rez.Audios.crys7, Rez.Audios.crys8, Rez.Audios.crys9,
                       Rez.Audios.crys10, Rez.Audios.crys11, Rez.Audios.crys12];
            if (part == 0) {
                var a = new [23];
                for (var i = 0; i < 12; i++) { a[i] = Application.loadResource(ids[i]); }
                mAud = a;
            } else if (mAud != null) {
                var a = mAud;
                for (var i = 12; i < 23; i++) { a[i] = Application.loadResource(ids[i]); }
                mMus = Application.loadResource(Rez.Audios.music);
                Audio.Output.registerStateChangeHandler(method(:onAudState));
            }
        } catch (e) {
            mAud = null;
            if (DIAGNOSTICS) { System.println("#S audio load failed: " + e.getErrorMessage()); }
        }
    }

    //! Options menu: each press plays one kind of sound and says which, so a
    //! silent watch shows where the sound stops.
    function soundTest() {
        var k = mSndTest, r;
        mSndTest = (k + 1) % 3;
        try {
            if (k == 0) {
                Attention.playTone(Attention.TONE_LOUD_BEEP);
                r = "1/3 system beep";
            } else if (k == 1) {
                if (mSfx != null) {
                    Attention.playTone(mSfx[5]);
                    r = "2/3 app tones";
                } else {
                    r = "2/3 no tone profiles";
                }
            } else if (mAud != null) {
                Audio.Output.play(mAud[5], 0);
                r = "3/3 sound file";
            } else {
                r = "3/3 no audio in this software";
            }
        } catch (e) {
            r = (k + 1) + "/3 failed: " + e.getErrorMessage();
        }
        if (DIAGNOSTICS) { System.println("#S test " + r + " tones=" + System.getDeviceSettings().tonesOn); }
        return r;
    }

    function playMusic(pos, now) {
        try {
            Audio.Output.play(mMus, pos);
        } catch (e) {
            if (DIAGNOSTICS) { mAudErr++; }
        }
        // play() blocks while the watch starts the sound, so the music's clock
        // starts when it returns
        var t = System.getTimer();
        mMusOn = true;
        mMusT = t - pos;
        mPlayT = t;
        mAudSt = 1;
        if (DIAGNOSTICS) { audLog("music " + pos, t - now); }
    }

    function onAudState(state) {
        var now = System.getTimer();
        if (DIAGNOSTICS) { audLog("state " + state, now - mPlayT); }
        if (state == Audio.Output.PLAYBACK_STOPPED) {
            // a source that play() replaced reports its stop just afterwards
            if (now - mPlayT < 300) { return; }
            mAudSt = state;
            // the loop ran out: start it again without waiting for a frame
            if (mMusOn && now - mMusT > MUS_MS - 600) { playMusic(0, now); }
            return;
        }
        mAudSt = state;
        if (DIAGNOSTICS && state == Audio.Output.PLAYBACK_ERROR) {
            mAudErr++;
            if (mAudErr < 4) { System.println("#S audio error " + Audio.Output.getError()); }
        }
    }

    //! With stats on, every sound started and every state the watch reports
    //! goes to the log with how long the call took.
    function audLog(what, ms) {
        if (DIAGNOSTICS && audLogOn()) { System.println("#S " + (System.getTimer() % 1000000) + " " + what + " " + ms + "ms"); }
    }

    (:notrace)
    function audLogOn() {
        return mShowStats;
    }

    (:trace)
    function audLogOn() {
        return true;
    }

    //! Play effect i. One already playing is cut off unless it matters more.
    function sfx(i, pri) {
        if (!soundIsOn() || mPerf >= 0) { return; }
        var now = System.getTimer();
        if (now < mSndEnd && pri < mSndPri) { return; }
        if (mAud != null && (mOpt & OPT_WAV) != 0) {
            if (pri < 2) {
                if ((mOpt & OPT_BEEP) != 0 && mSfx != null) {
                    try {
                        Attention.playTone(mSfx[i]);
                    } catch (e) {
                    }
                }
                return;
            }
            if (mMusOn) {
                mMusPos = (now - mMusT) % MUS_MS;
                mMusOn = false;
            }
            try {
                Audio.Output.play(mAud[i], 0);
            } catch (e) {
                if (DIAGNOSTICS) { mAudErr++; }
            }
            var t = System.getTimer();
            mPlayT = t;
            mAudSt = 1;
            mSndEnd = t + ((i < 10) ? mAudMs[i] : 170);
            if (DIAGNOSTICS) { audLog("fx " + i, t - now); }
        } else {
            if (mSfx == null) { return; }
            try {
                Attention.playTone(mSfx[i]);
            } catch (e) {
            }
            mSndEnd = now + mSfxMs[i];
            mCut = true;
            if (DIAGNOSTICS) { sndLog("fx", i); }
        }
        mSndPri = pri;
    }

    //! Once a frame. Sound files: start the loop, pick it up after an effect,
    //! stop it when it should not be playing. Tones: start the next bar when
    //! one is due, and pick the bar back up at the right note after an effect
    //! has cut into it.
    function music(now) {
        var want = mSoundOn && (mOpt & 12288) == 12288 && mPerf < 0 && (mState == ST_PLAY || mState == ST_TITLE);
        var aud = mAud != null && (mOpt & OPT_WAV) != 0;
        if (mMusOn) {
            if (!want || !aud) {
                mMusPos = (now - mMusT) % MUS_MS;
                mMusOn = false;
                try {
                    Audio.Output.stop();
                } catch (e) {
                }
            } else if (now - mMusT >= MUS_MS + 150) {
                // for a watch that never reports the loop ending
                playMusic(0, now);
            } else if (mAudSt != 1 && now - mPlayT > 1500 && now - mMusT < MUS_MS - 600) {
                // the watch says the music stopped part-way: pick it up where it should be
                if (DIAGNOSTICS) { audLog("music lost, state " + mAudSt, 0); }
                playMusic(now - mMusT, now);
            }
            return;
        }
        if (now < mSndEnd) { return; }
        if (!want || (!aud && mBars == null)) {
            mBarT = 0;
            return;
        }
        if (aud) {
            playMusic(mMusPos, now);
            return;
        }
        var n = (mState == ST_TITLE) ? 4 : 8;   // the title loops the arpeggio half
        var d = now - mBarT;
        if (mBarT == 0) {
            mBar = 0;
            mBarT = now;
        } else if (d >= 1000) {
            mBar = (mBar + 1) % n;
            mBarT = (d < 1250) ? mBarT + 1000 : now;
        } else {
            if (mCut) {
                mCut = false;
                var s = (d + 40) / 125;
                if (s < 8) {
                    try {
                        Attention.playTone({:toneProfile => mBars[mBar].slice(s, null)});
                    } catch (e) {
                    }
                    if (DIAGNOSTICS) { sndLog("bar " + mBar + " from", s); }
                }
            }
            return;
        }
        mCut = false;
        try {
            Attention.playTone(mBarOpt[mBar]);
        } catch (e) {
        }
        if (DIAGNOSTICS) { sndLog("bar", mBar); }
    }

    (:notrace)
    function sndLog(what, n) {
    }

    (:trace)
    function sndLog(what, n) {
        System.println("#S " + System.getTimer() + " " + what + " " + n);
    }

    // ------------------------------------------------------------------- game

    function autopilot() {
        var r = mShipRow + 3;
        var tx = (rxl[r & 31] + rxr[r & 31]) / 2.0;
        for (var i = 1; i <= 4; i++) {
            var ob = robj[(mShipRow + i) & 31];
            if (ob != 0) {
                var ox = (ob >> 2) - 1024;
                if ((ob & 3) == 1) {
                    if (ox - mShipX < 75 && mShipX - ox < 75) { tx = ox + ((ox > tx) ? -95 : 95); }
                } else {
                    tx = ox;
                }
                break;
            }
        }
        var v = (tx - mShipX) / 60.0;
        return (v > 1.0) ? 1.0 : ((v < -1.0) ? -1.0 : v);
    }

    function step(dtms) {
        var dt = dtms * 0.001;
        var st = mState;
        mTime += dtms;

        var steer = 0.0;
        if (st == ST_TITLE || mAuto) {
            steer = autopilot();
        } else if (st == ST_PLAY) {
            if (mHold != 0 && mTime >= mRepeatAt) { stepSide(mHold); }
            if (mNudgeT > 0) { steer += mNudge; mNudgeT -= dtms; }
            if (mTilt && mTiltRate == 0) {
                // Twist: how far the watch has turned from straight ahead.
                // Clockwise seen from above steers right. Full lock is 22 degrees.
                var h = heading();
                if (h != null) {
                    if (DIAGNOSTICS) { mHNow = h; }
                    var d = h - mH0;
                    if (d > 3.14159) { d -= 6.28319; } else if (d < -3.14159) { d += 6.28319; }
                    var v = 0.0, follow = 1.5;
                    if (d > 0.05) {
                        v = (d - 0.05) * 3.0;
                        follow = 0.2;
                    } else if (d < -0.05) {
                        v = (d + 0.05) * 3.0;
                        follow = 0.2;
                    }
                    // Straight ahead follows the watch: quickly inside the dead
                    // zone, so a slow turn of the body steers nothing, and
                    // slowly outside it, so a held turn fades over seconds.
                    mH0 += d * follow * dt;
                    if (mH0 > 6.28319) { mH0 -= 6.28319; } else if (mH0 < -6.28319) { mH0 += 6.28319; }
                    mTiltF += (v - mTiltF) * 0.6;
                    steer += mTiltF;
                }
            } else if (mTilt) {
                // the reads themselves are made in onUpdate, before the frame is timed
                var v = (mAx - mAx0) / 330.0;
                if (v > -0.06 && v < 0.06) { v = 0.0; }
                // samples are a quarter of a second or more apart, so little smoothing:
                // any more is lag the player feels
                mTiltF += (v - mTiltF) * 0.7;
                steer += mTiltF;
            }
            if (steer > 1.0) { steer = 1.0; } else if (steer < -1.0) { steer = -1.0; }
        }

        var target = 480.0;
        var was = mBoosting;
        mBoosting = false;
        if (st == ST_PLAY) {
            target = 540.0 + 460.0 * mDiff;
            if (mBoostT > 0) { mBoostT -= dtms; }
            if (mBoostT > 0 && mEnergy > 0.0) {
                mBoosting = true;
                target *= 1.45;
                mEnergy -= dt * 0.3;
                if (!was) { sfx(7, 0); }
            } else if (mEnergy < 1.0) {
                mEnergy += dt * 0.04;
            }
            if (mScrape) { target *= 0.55; }
        } else if (st == ST_DEAD) {
            target = 0.0;
            mDeadT += dt;
            // after the text appears, and once the wreck has been heard out
            if (mNewBest && !mFanfare && mDeadT > 1.2 && System.getTimer() >= mSndEnd) {
                mFanfare = true;
                sfx(5, 3);
            }
        }
        var k = dt * 2.5;
        if (k > 1.0) { k = 1.0; }
        mSpeed += (target - mSpeed) * k;

        k = dt * 9.0;
        if (k > 1.0) { k = 1.0; }
        if (st == ST_DEAD) { steer = 0.0; }
        mVx += (steer * 430.0 - mVx) * k;
        var cvs = rcv[mShipRow & 31];
        mShipX += (mVx - cvs * mSpeed * 0.0026) * dt;
        mBank += (mVx * 0.0023255814 - mBank) * k;

        var adv = mSpeed * dt;
        mZf += adv;
        while (mZf >= 128.0) { mZf -= 128.0; mCamRow++; }
        if (mGenTop < mCamRow + 22) {
            var timingRows = mPerf >= 0 || (DIAGNOSTICS && mShowStats);
            var tg = timingRows ? System.getTimer() : 0;
            while (mGenTop < mCamRow + 22) { mGenTop++; genRow(mGenTop); }
            if (timingRows) { mPf[10] += System.getTimer() - tg; }
        }

        // Everything the ship crossed this frame.
        var sr = mCamRow + ((mZf + 150.0) * 0.0078125).toNumber();
        while (mShipRow < sr) {
            mShipRow++;
            if (st == ST_PLAY) { crossRow(mShipRow & 31); }
        }

        var ri = mShipRow & 31;
        var rn = (mShipRow + 1) & 31;
        var rxlL = rxl, rxrL = rxr, rflL = rfl;
        var xl = ((rxlL[ri] > rxlL[rn]) ? rxlL[ri] : rxlL[rn]) + 26;
        var xr = ((rxrL[ri] < rxrL[rn]) ? rxrL[ri] : rxrL[rn]) - 26;
        mScrape = false;
        if (mShipX < xl) { mShipX = xl; if (mVx < 0) { mVx = 0.0; } mScrape = true; }
        else if (mShipX > xr) { mShipX = xr; if (mVx > 0) { mVx = 0.0; } mScrape = true; }
        if (mScrape && st == ST_PLAY) {
            mChain = 0;
            setMult();
            if ((mFrame & 1) == 0) { spawn(mShipSX + ((mShipX <= xl) ? -40 : 40), mShipSY, 1, 160); }
            if (mTime - mScrapeT > 220) {
                mScrapeT = mTime;
                buzz(40, 60);
                sfx(6, 0);
            }
        }

        // Camera trails the ship and rides the floor.
        k = dt * 6.0;
        if (k > 1.0) { k = 1.0; }
        mCamX += (mShipX * 0.82 - mCamX) * k;
        var t = mZf * 0.0078125;
        var f0 = rflL[mCamRow & 31], f1 = rflL[(mCamRow + 1) & 31];
        var fc = (f0 + (f1 - f0) * t) * 0.125;
        mCamY += (fc + 76.0 - mCamY) * k;
        var fs = rflL[ri] * 0.125;
        var k16 = k * 1.6;
        if (k16 > 1.0) { k16 = 1.0; }
        mShipY += (fs + 30.0 + sinT[(mTime >> 3) & 255] * 0.00244140625 - mShipY) * k16;
        var slope = (rflL[(mCamRow + 6) & 31] - f1) * 0.0001953125;
        var k3 = dt * 3.0;
        if (k3 > 1.0) { k3 = 1.0; }
        mPitch += (slope * mF * 0.5 - mPitch) * k3;
        mHeading += rcv[mCamRow & 31] * mSpeed * dt * mF * 0.00000762939453125;
        if (mHeading >= 1600.0) { mHeading -= 1600.0; } else if (mHeading < 0.0) { mHeading += 1600.0; }

        if (mInvuln > 0.0) { mInvuln -= dt; }
        if (mFlash > 0.0) { mFlash -= dt; }
        if (mShake > 0.0) { mShake -= dt; }

        if (st == ST_PLAY) {
            mDist += adv * mMult;
            mDiff = mDist * 0.00000714285714285714;
            if (mDiff > 1.0) { mDiff = 1.0; }
            mCurveAmp = 34 + (mDiff * 40).toNumber();
            var sc = (mDist * 0.0416666667).toNumber() + mBonus;
            if (sc != mScore) {
                mScore = sc;
                if (mDigs == null || mNoBmp) { mScoreStr = sc.toString(); }
            }
        }

        // particles (Q4 fixed-point integers)
        if (mTime < pUntil) {
            var g = (520 * dtms) >> 6;
            var px = pX, py = pY, pvx = pVx, pvy = pVy, plf = pLife;
            for (var i = 0; i < 8; i++) {
                if (plf[i] > 0) {
                    plf[i] -= dtms;
                    px[i] += (pvx[i] * dtms) >> 10;
                    py[i] += (pvy[i] * dtms) >> 10;
                    pvy[i] += g;
                }
            }
        }
    }

    function setMult() {
        var m = 1 + mChain / 4;
        if (m > 8) { m = 8; }
        if (m != mMult) {
            if (m > mMult) { sfx(2, 1); }
            mMult = m;
            mMultStr = (m > 1) ? "x" + m : "";
        }
    }

    function crossRow(ri) {
        var ob = robj[ri];
        if (ob == 0) { return; }
        var t = ob & 3;
        var dx = mShipX - ((ob >> 2) - 1024);
        if (dx < 0) { dx = -dx; }
        if (t == 2) {
            if (dx < 50) {
                robj[ri] = 0;
                mChain++;
                setMult();
                mBonus += 25 * mMult;
                mEnergy += 0.07;
                if (mEnergy > 1.0) { mEnergy = 1.0; }
                sfx(9 + ((mChain > 13) ? 13 : mChain), 0);
            } else {
                mChain = 0;
                setMult();
            }
        } else if (t == 3) {
            if (dx < 48) {
                mEnergy = 1.0;
                mBoostT = 1400;
                mBonus += 60;
                buzz(30, 40);
                sfx(1, 1);
            }
        } else if (dx < 40 && mInvuln <= 0.0 && mPerf < 0) {
            robj[ri] = 0;
            mShield--;
            mChain = 0;
            setMult();
            mFlash = 0.45;
            mShake = 0.4;
            mInvuln = 1.3;
            mSpeed *= 0.5;
            spawn(mShipSX, mShipSY - 20, 12, 320);
            if (mShield <= 0) {
                die();
            } else {
                buzz(80, 140);
                sfx(3, 2);
            }
        }
    }

    function die() {
        mState = ST_DEAD;
        mScoreStr = mScore.toString();
        mDeadT = 0.0;
        mShake = 0.7;
        spawn(mShipSX, mShipSY, 28, 420);
        buzz(100, 420);
        sfx(4, 3);
        if (mScore > mBest) {
            mBest = mScore;
            mNewBest = true;
            Application.Storage.setValue("best", mBest);
        }
    }

    function spawn(x, y, n, v) {
        pUntil = mTime + 900;
        if (n > 8) { n = 8; }
        var px = pX, py = pY, pvx = pVx, pvy = pVy, plf = pLife, s = sinT;
        for (var i = 0; i < n; i++) {
            var j = pNext;
            pNext = (j + 1) & 7;
            var a = rnd(256);
            var sp = (v * (40 + rnd(60))) / 100;
            px[j] = x << 4; py[j] = y << 4;
            pvx[j] = (s[(a + 64) & 255] * sp) >> 6;
            pvy[j] = ((s[a] * sp) >> 6) - ((v * 6) & -1);
            plf[j] = 350 + rnd(500);
        }
    }

    // ----------------------------------------------------------------- render

    (:notrace)
    function hookDc(dc) {
        return dc;
    }

    (:trace)
    function hookDc(dc) {
        var d = TraceScript.run(self, dc);
        mNoBmp = d != dc;
        return d;
    }

    function onUpdate(dc) {
        var t0 = System.getTimer();
        var gap = t0 - mTEnd;
        syncZones();
        // A tilt read stalls the app for a tenth of a second. It is made here,
        // before the frame takes its time step, so the step covers the stall
        // and the frame shows the world where it is now. Made inside the step,
        // the frame showed where the world was before the stall and the next
        // one jumped.
        if (mTilt && mTiltRate > 0 && mState == ST_PLAY && mPerf < 0 && mLoad >= 20) {
            tiltRead(t0);
            t0 = System.getTimer();
        }
        var dtms = t0 - mLast;
        var real = dtms;
        mLast = t0;
        if (dtms < 1) { dtms = 1; } else if (dtms > 250) { dtms = 250; }
        mFrame++;
        if (mLoad < 20) {
            loadStep(mLoad);
            mLoad++;
            if (mLoad == 20 && mPerf >= 0) { perfBegin(); }
            dc.setColor(0xFFFFFF, 0x120A34);
            dc.clear();
            txt(dc, 4, mH / 2, Graphics.FONT_LARGE, "RIFT RUNNER", 0xFFFFFF, 0xFF4080, 3);
            dc.setColor(0x40E0FF, -1);
            dc.setPenWidth(6);
            dc.drawArc(mW / 2, mH / 2, mW / 2 - 10, Graphics.ARC_CLOCKWISE, 90, 90 - mLoad * 18);
            dc.setPenWidth(1);
            mTEnd = System.getTimer();
            return;
        }
        if (mState == ST_RES) {
            drawResults(hookDc(dc));
            return;
        }
        if (mPerf >= mPfNames.size()) {
            perfDone();
            WatchUi.requestUpdate();
            return;
        }
        if (mPerf >= 0 && mBench <= 28) {
            if (mBench == 28) {
                // every raw cost is in: on to the configurations
                mBench = 29;
                perfBegin();
            } else {
                bench(dc, gap);
            }
            mTEnd = System.getTimer();
            WatchUi.requestUpdate();
            return;
        }
        if (mTilt && mBatchNew && mBatchChk < 4 && mPerf < 0 && mTiltRate > 0) { checkBatch(); }
        dc = hookDc(dc);
        var opt = mOpt;
        if (((opt & OPT_HALF) != 0) != mLitHalf) {
            mLitHalf = !mLitHalf;
            mRelit = (mCamRow > 2) ? mCamRow - 1 : 1;
        }
        if (mRelit >= 0) {
            for (var n = 0; n < 8 && mRelit <= mGenTop; n++) {
                lightRow(mRelit);
                mRelit++;
            }
            if (mRelit > mGenTop) { mRelit = -1; }
        }
        if (mFixedDt != 0) { dtms = mFixedDt; }
        if (mState != ST_PAUSE && (opt & OPT_FREEZE) == 0) {
            // a long frame is stepped in pieces of at most 90 ms, so the ship
            // cannot pass through anything in one stride
            var ns = (dtms + 89) / 90;
            var ds = dtms / ns;
            for (var si = 0; si < ns; si++) { step(ds); }
        }
        music(t0);
        var timing = mPerf >= 0 || (DIAGNOSTICS && mShowStats);
        var t1 = timing ? System.getTimer() : 0;
        if ((opt & OPT_EMPTY) == 0) {
            render(dc);
        } else {
            dc.setColor(0, 0x120A34);
            dc.clear();
            if (timing) { mT1 = t1; mT2 = t1; mT3 = t1; }
        }
        var t2 = timing ? System.getTimer() : 0;
        if ((opt & OPT_HUD) != 0) { hud(dc); }
        var t3 = System.getTimer();
        govern(t3 - t0, dtms);
        if (timing) {
            var pf = mPf;
            pf[0] += t1 - t0;
            pf[1] += mT1 - t1;
            pf[2] += mT2 - mT1;
            pf[3] += mT3 - mT2;
            pf[4] += t2 - mT3;
            pf[5] += t3 - t2;
            pf[6] += gap;
            pf[7] += real;
            pf[8]++;
        }
        if (mPerf >= 0) {
            dc.setColor(0xFFFF80, -1);
            dc.drawText(mW / 2, (mH * 30) / 100, Graphics.FONT_XTINY, mPerfStr,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            perfTick();
            if ((opt & OPT_CHAIN) != 0) { WatchUi.requestUpdate(); }
        } else {
            if (DIAGNOSTICS && mShowStats && mPf[8] == 32) { profLine(); }
            // A frame slower than the tick asks for the next one itself, so
            // the wait for a timer drops out wherever the system honours it.
            if ((opt & OPT_CHAIN) != 0 && t3 - t0 > 14 && mState != ST_PAUSE) { WatchUi.requestUpdate(); }
        }
        if (timing) { mTEnd = t3; }
    }

    function profLine() {
        var pf = mPf;
        if (DIAGNOSTICS && mShowStats) {
            mStat2 = "s" + (pf[0] >> 5) + " k" + (pf[1] >> 5) + " p" + (pf[2] >> 5) + " l" + (pf[3] >> 5)
                + " r" + (pf[4] >> 5) + " h" + (pf[5] >> 5) + " g" + (pf[6] >> 5) + " a" + (pf[9] >> 5);
            System.println("#P iv=" + pf[7] + " step=" + pf[0] + " sky=" + pf[1] + " proj=" + pf[2]
                + " land=" + pf[3] + " rest=" + pf[4] + " hud=" + pf[5] + " gap=" + pf[6]
                + " acc=" + pf[9] + " gen=" + pf[10] + " M=" + mM + " t=" + mPace + " st=" + mState + " opt=" + mOpt + " (ms per 32 frames)");
        }
        for (var i = 0; i < 11; i++) { pf[i] = 0; }
    }

    //! The benchmark's first part: raw costs, one per frame so each stays far inside the
    //! watchdog. The time inside the callback catches the interpreter and any
    //! drawing done on the spot; the gap before the next callback catches the
    //! screen flush and any drawing the system defers.
    function bench(dc, gap) {
        var n = mBench;
        var w = mW, h = mH, i, x = 7, y = 3;
        if (n > 0) {
            if (DIAGNOSTICS) { System.println("#G " + (n - 1) + " gap=" + gap); }
            mBg[n - 1] = gap;
        }
        dc.setColor(0x202040, 0x120A34);
        dc.clear();
        var gon = null, bmp = null;
        if ((n & 7) == 0) { awake(); }
        if (n == 22 && (Graphics has :createBufferedBitmap)) {
            try {
                bmp = Graphics.createBufferedBitmap({:width => 160, :height => 48}).get();
                var bd = bmp.getDc();
                bd.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
                bd.clear();
                bd.drawText(80, 24, Graphics.FONT_SMALL, "123456",
                    Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } catch (e) {
                bmp = null;
            }
        }
        if (n == 13) {
            gon = new [12];
            for (i = 0; i < 12; i++) {
                gon[i] = [w / 2 + ((sinT[(i * 21 + 64) & 255] * 62) >> 10), h / 2 + ((sinT[(i * 21) & 255] * 26) >> 10)];
            }
        }
        var t = System.getTimer();
        if (n == 0) {
            for (i = 0; i < 1200; i++) { x = (x * 3 + i) >> 1; }
        } else if (n == 1) {
            var P = pts, pt;
            for (i = 0; i < 300; i++) {
                pt = P[i];
                pt[0] = (x - i * y) >> 15;
                pt[1] = (y - i * x) >> 15;
                x += 4000; y -= 3000;
            }
        } else if (n == 2) {
            for (i = 0; i < 6; i++) {
                dc.setColor(0x101020 * (i + 1), 0);
                dc.fillRectangle(0, 0, w, h);
            }
        } else if (n == 3) {
            var q = mQd;
            q[0][0] = -20; q[0][1] = 10; q[1][0] = w + 20; q[1][1] = -10;
            q[2][0] = w + 20; q[2][1] = h; q[3][0] = -20; q[3][1] = h + 20;
            for (i = 0; i < 6; i++) {
                dc.setColor(0x101020 * (i + 1), 0);
                dc.fillPolygon(q);
            }
        } else if (n == 4 || n == 5) {
            // 200 far-terrain sized quads, then 60 near-terrain sized ones
            var q = mQd, c = (n == 4) ? 200 : 60, sx = (n == 4) ? 24 : 120, sy = (n == 4) ? 10 : 50;
            for (i = 0; i < c; i++) {
                x = (i * 37) % (w - sx);
                y = (i * 53) % (h - sy);
                q[0][0] = x; q[0][1] = y; q[1][0] = x + sx; q[1][1] = y + 3;
                q[2][0] = x + sx + 4; q[2][1] = y + sy; q[3][0] = x - 3; q[3][1] = y + sy - 2;
                dc.setColor((0x030507 * i) & 0xFFFFFF, 0);
                dc.fillPolygon(q);
            }
        } else if (n == 6) {
            dc.setColor(0xFFFFFF, -1);
            for (i = 0; i < 8; i++) {
                dc.drawText(w / 2, 60 + i * 40, Graphics.FONT_SMALL, "RIFT 12345", Graphics.TEXT_JUSTIFY_CENTER);
            }
        } else if (n == 7) {
            dc.setAntiAlias(true);
            dc.setPenWidth(7);
            dc.setColor(0x40E0FF, -1);
            for (i = 0; i < 4; i++) {
                dc.drawArc(w / 2, h / 2, w / 2 - 9 - i * 12, Graphics.ARC_CLOCKWISE, 210, 150);
            }
            dc.setPenWidth(1);
            dc.setAntiAlias(false);
        } else if (n == 8) {
            // what starting a sound costs; silent when sound is switched off
            if (mSfx != null && (mSaveOpt & OPT_SOUND) != 0) {
                for (i = 0; i < 4; i++) { Attention.playTone(mSfx[10 + i * 3]); }
            }
        } else if (n == 9) {
            for (i = 0; i < 200; i++) { dc.setColor(((i & 1) != 0) ? 0x3050A0 : 0x305090, 0); }
        } else if (n == 10 || n == 12) {
            // one quad over and over, no colour change: 200 small, then 60 medium
            var q = mQd, c = (n == 10) ? 200 : 60, sx = (n == 10) ? 24 : 120, sy = (n == 10) ? 10 : 50;
            x = w / 2 - sx / 2; y = h / 2 - sy / 2;
            q[0][0] = x; q[0][1] = y; q[1][0] = x + sx; q[1][1] = y + 3;
            q[2][0] = x + sx + 4; q[2][1] = y + sy; q[3][0] = x - 3; q[3][1] = y + sy - 2;
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < c; i++) { dc.fillPolygon(q); }
        } else if (n == 11) {
            var tr = mTri;
            tr[0][0] = w / 2 - 60; tr[0][1] = h / 2 - 25; tr[1][0] = w / 2 + 60; tr[1][1] = h / 2 - 20;
            tr[2][0] = w / 2; tr[2][1] = h / 2 + 25;
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < 60; i++) { dc.fillPolygon(tr); }
        } else if (n == 13) {
            // 60 polygons of the same size with 12 corners
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < 60; i++) { dc.fillPolygon(gon); }
        } else if (n == 14) {
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < 200; i++) { dc.fillRectangle(w / 2 - 12, h / 2 - 5, 24, 10); }
        } else if (n == 15) {
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < 100; i++) { dc.drawLine(w / 2 - 60, h / 2 - 25, w / 2 + 60, h / 2 + 25); }
        } else if (n == 16) {
            dc.setColor(0x3050A0, 0);
            for (i = 0; i < 60; i++) { dc.fillCircle(w / 2, h / 2, 20); }
        } else if (n == 17) {
            // four accelerometer reads, as tilt steering makes them
            for (i = 0; i < 4; i++) { readAccel(); }
        } else if (n == 18) {
            if (mVibe && (Attention has :vibrate)) {
                for (i = 0; i < 2; i++) { Attention.vibrate([new Attention.VibeProfile(20, 20)]); }
            }
        } else if (n == 19) {
            // four new rows of world
            for (i = 0; i < 4; i++) { mGenTop++; genRow(mGenTop); }
        } else if (n == 20) {
            for (i = 0; i < 4; i++) { drawShip(dc); }
        } else if (n == 21) {
            for (i = 0; i < 4; i++) { hud(dc); }
        } else if (n == 22) {
            // 20 blits of a small off-screen bitmap with text on it
            if (bmp != null) {
                for (i = 0; i < 20; i++) { dc.drawBitmap(w / 2 - 80, h / 2 - 24, bmp); }
            }
        } else if (n == 23) {
            for (i = 0; i < 8; i++) { step(33); }
        } else if (n == 24) {
            // what starting a sound file costs: four crystal effects
            if (mAud != null && (mSaveOpt & OPT_SOUND) != 0) {
                for (i = 0; i < 4; i++) { Audio.Output.play(mAud[10 + i * 3], 0); }
            }
        } else if (n == 25) {
            // the music, started four seconds in, and stopped again
            if (mAud != null && (mSaveOpt & OPT_SOUND) != 0) {
                Audio.Output.play(mMus, 4000);
                Audio.Output.stop();
            }
        } else if (n == 26) {
            // asking the watch ten times what is playing and where it has got to
            if (mAud != null) {
                for (i = 0; i < 10; i++) {
                    Audio.Output.getState();
                    Audio.Output.getPosition();
                }
            }
        } else if (n == 27) {
            // asking for the compass heading ten times, as twist steering does once a frame
            for (i = 0; i < 10; i++) { heading(); }
        }
        if (n < 28) {
            t = System.getTimer() - t;
            mBr[n] = t;
            if (DIAGNOSTICS) { System.println("#B " + n + " ms=" + t); }
        }
        // after the last stage, the configurations
        mBench = n + 1;
    }

    //! Fills use setColor, never setFill: in the simulator's watchdog accounting
    //! setFill costs about three times as much per call, and once a fill tool
    //! is set it overrides setColor for the rest of the Dc's life. So the
    //! renderer is opaque colours only, with no alpha or blend modes.
    function render(dc) {
        // The half mesh is drawn from here, not from inside renderFull: they
        // have too many locals between them to share the stack.
        if (renderFull(dc)) {
            var timing = mPerf >= 0 || (DIAGNOSTICS && mShowStats);
            halfProject(mM);
            if (timing) { mT2 = System.getTimer(); }
            var near = halfFill(dc, mM, mOpt);
            if (timing) { mT3 = System.getTimer(); }
            if ((mOpt & OPT_SHIP) != 0) {
                if (mState != ST_DEAD) { drawShip(dc); }
                if (near != 0) { drawObj(dc, near & 31, near >> 5, 0); }
                drawParts(dc);
            }
        }
        dc.setAntiAlias(false);
    }

    //! The sky, then the full-resolution terrain and everything on it.
    //! @return true when the sky is drawn and the half mesh is wanted instead
    function renderFull(dc) {
        // Camera for this frame. Everything in the loops below is a local:
        // locals are slots, members and globals are hash lookups.
        var roll = mBank * 0.26 + rcv[mCamRow & 31] * 0.0016;
        var ra = (roll * 40.7436654).toNumber();
        var cr = sinT[(ra + 64) & 255];
        var sr = sinT[ra & 255];
        var PX = mW / 2;
        var PY = mH / 2 - 38 + mPitch.toNumber();
        if (mShake > 0.0) {
            var amp = (mShake * 22).toNumber() + 1;
            PX += rnd(amp * 2) - amp;
            PY += rnd(amp * 2) - amp;
        }
        var camx = (mCamX * 8).toNumber();
        var camy = (mCamY * 8).toNumber();
        var camRow = mCamRow;
        var zf = (mZf * 4).toNumber();
        var M = mM;
        fCr = cr; fSr = sr; fPX = PX; fPY = PY; fCamX = camx; fCamY = camy; fZf = zf;

        var i, j, k, a, b, x, y, pt;
        var opt = mOpt;
        var sky = (opt & OPT_SKY) != 0;

        // ---- sky: bands rotated with the horizon, then sun, stars, range
        dc.setColor(0, sky ? 0x241252 : 0x4A2A6E);
        dc.clear();
        dc.setAntiAlias(true);
        var lx = (270 * cr) >> 10, ly = (270 * sr) >> 10;
        var sp = mSkyP, sq = mSkyQ;
        var sL = sp[0], sR = sp[1];
        sL[0] = PX - lx; sL[1] = PY + ly;
        sR[0] = PX + lx; sR[1] = PY - ly;
        if (sky) {
            var sc = skyCol, nx, ny;
            nx = PX - ((46 * sr) >> 10); ny = PY - ((46 * cr) >> 10);
            sL = sp[2]; sR = sp[3];
            sL[0] = nx - lx; sL[1] = ny + ly; sR[0] = nx + lx; sR[1] = ny - ly;
            dc.setColor(sc[0], 0);
            dc.fillPolygon(sq[0]);
            nx = PX - ((122 * sr) >> 10); ny = PY - ((122 * cr) >> 10);
            sL = sp[4]; sR = sp[5];
            sL[0] = nx - lx; sL[1] = ny + ly; sR[0] = nx + lx; sR[1] = ny - ly;
            dc.setColor(sc[1], 0);
            dc.fillPolygon(sq[1]);

            var hp = mHeading.toNumber();
            dc.setColor(0xFFF4E0, 0);
            var su = starU, sw = starV;
            for (i = 0; i < 4; i++) {
                a = su[i] - (hp >> 1);
                if (a < -800) { a += 1600; }
                if (a > -240 && a < 240) {
                    b = sw[i];
                    y = PY - ((a * sr + b * cr) >> 10);
                    if (y >= 0) {
                        dc.fillRectangle(PX + ((a * cr - b * sr) >> 10), y, 3, 3);
                    }
                }
            }

            a = 60 - hp;
            if (a < -800) { a += 1600; }
            if (a > -290 && a < 290) {
                x = PX + ((a * cr - 34 * sr) >> 10);
                y = PY - ((a * sr + 34 * cr) >> 10);
                if (mSunBmp != null && !mNoBmp) {
                    dc.drawBitmap(x - 65, y - 65, mSunBmp);
                } else {
                    dc.setAntiAlias(false);
                    dc.setColor(0xF4806A, 0);
                    dc.fillCircle(x, y, 64);
                    dc.setColor(0xFFA878, 0);
                    dc.fillCircle(x, y, 48);
                    dc.setColor(0xFFECB0, 0);
                    dc.fillCircle(x, y, 34);
                    dc.setAntiAlias(true);
                }
            }

            var mt = mMtn, mh = mtnH;
            j = hp / 96;
            a = -240 - (hp - j * 96);
            var acr = a * cr, asr = a * sr;
            var dcr = 96 * cr, dsr = 96 * sr;
            for (i = 0; i < 6; i++) {
                b = mh[(j + i) & 31];
                pt = mt[i];
                pt[0] = PX + ((acr - b * sr) >> 10);
                pt[1] = PY - ((asr + b * cr) >> 10);
                acr += dcr; asr += dsr;
            }
            acr -= dcr; asr -= dsr;
            pt = mt[6];
            pt[0] = PX + ((acr + 4 * sr) >> 10);
            pt[1] = PY - ((asr - 4 * cr) >> 10);
            acr -= 480 * cr; asr -= 480 * sr;
            pt = mt[7];
            pt[0] = PX + ((acr + 4 * sr) >> 10);
            pt[1] = PY - ((asr - 4 * cr) >> 10);
            dc.setColor(0x6E2C7C, 0);
            dc.fillPolygon(mt);
        }

        // Ground haze, the colour terrain fades into.
        var hnx = PX + ((70 * sr) >> 10);
        var hny = PY + ((70 * cr) >> 10);
        sL = sp[6]; sR = sp[7];
        sL[0] = hnx - lx; sL[1] = hny + ly;
        sR[0] = hnx + lx; sR[1] = hny - ly;
        dc.setColor(0xB8507C, 0);
        dc.fillPolygon(sq[2]);

        if (mPerf >= 0 || (DIAGNOSTICS && mShowStats)) { mT1 = System.getTimer(); }
        if (mStop == 1) { return false; }
        var so = (opt & OPT_SHIP) != 0;
        if ((opt & OPT_LAND) == 0) {
            mT2 = mT1; mT3 = mT1;
            if (so) { drawShip(dc); }
            return false;
        }
        if ((opt & OPT_HALF) != 0) { return true; }
        // strips from lk on are drawn two cells wide
        var lk = ((opt & OPT_COARSE) != 0) ? 3 : 7;

        // ---- project the mesh
        // One divide per row, then two multiplies per vertex. The row's roll,
        // perspective, screen centre and camera height are all folded into
        // A, B and the two accumulators, which step across with adds:
        //   x' = (xa - h*B) >> 15      y' = (ya - h*A) >> 15
        // Skipped outright: vertices under the floor quad, columns that
        // cannot reach the round screen, and every other column past row 7.
        var h = hts, P = pts, cv = rcv;
        var rP = rowP, rO = rowOff, rD = rowDz, rL = rowL, rR = rowR;
        var fa = rfa, fbb = rfb;
        var FPQ = mFPQ;
        var PXs = PX << 15, PYs = PY << 15;
        var sl = -((cv[camRow & 31] * zf) >> 9);
        var off = 0, dz = 80, dzn;
        var p, A, B, A9, B9, xa, ya, dA, dB, je, hd, hv, st, ri, x0, y0;
        var cL, cR, pL = 16, pR = -1, vL, vR, lo, hi, pa = 16, pb = 0, qa = 0, qb = 16, lim, ctr;
        for (k = 0; k <= M; k++) {
            p = FPQ / dz;
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            rP[k] = p; rO[k] = off; rD[k] = dz;
            ri = (camRow + k) & 31;
            // the strip beyond this row: its shear and visible columns
            sl += cv[ri];
            dzn = ((k + 1) << 9) - zf;
            if (dzn < 80) { dzn = 80; }
            lim = (dzn * 551) >> 8;
            ctr = camx + off + sl + 4096;
            cL = ((ctr - lim) >> 9) - 1;
            if (cL < 0) { cL = 0; }
            cR = ((ctr + lim) >> 9) + 1;
            if (cR > 15) { cR = 15; }
            rL[k] = cL; rR[k] = cR;
            // this row serves that strip and the nearer one
            vL = (cL < pL) ? cL : pL;
            vR = ((cR > pR) ? cR : pR) + 1;
            pL = cL; pR = cR;
            a = fa[ri]; b = fbb[ri];
            lo = (a > qa) ? a : qa;
            hi = (b < qb) ? b : qb;
            if (a < vL) { vL = a; }
            if (pa < vL) { vL = pa; }
            if (b > vR) { vR = b; }
            if (pb > vR) { vR = pb; }
            pa = a; pb = b; qa = a; qb = b;
            st = 1;
            if (k > lk) {
                st = 2;
                vL &= -2;
                vR = (vR + 1) & -2;
            }
            if (hi - lo <= st) { lo = vR; }

            A9 = A << 9; B9 = B << 9;
            x = -4096 - camx - off;
            x0 = PXs + x * A + camy * B;
            y0 = PYs - x * B + camy * A;
            dA = A9 * st; dB = B9 * st;
            j = k * 17;
            hd = ri * 17 - j;
            je = j + lo;
            j += vL;
            xa = x0 + vL * A9;
            ya = y0 - vL * B9;
            while (j <= je) {
                hv = h[j + hd];
                pt = P[j];
                pt[0] = (xa - hv * B) >> 15;
                pt[1] = (ya - hv * A) >> 15;
                xa += dA; ya -= dB;
                j += st;
            }
            if (lo < vR) {
                // hop the floor interior
                j = k * 17;
                je = j + vR;
                j += hi;
                xa = x0 + hi * A9;
                ya = y0 - hi * B9;
                while (j <= je) {
                    hv = h[j + hd];
                    pt = P[j];
                    pt[0] = (xa - hv * B) >> 15;
                    pt[1] = (ya - hv * A) >> 15;
                    xa += dA; ya -= dB;
                    j += st;
                }
            }
            off += sl;
            dz = dzn;
        }

        mT2 = System.getTimer();
        if (mStop == 2) { return false; }

        // ---- fill back to front
        var Q = quads, Q2 = quads2, cl = cols, cl2 = cols2, pl = pal;
        var fcc = rfc, obs = robj;
        var fq = mFq;
        mFogEnd += (M * 512 - mFogEnd) >> 3;
        var fog0 = (mFogEnd * 3) / 10;
        var fmul = (31 << 16) / (mFogEnd - fog0);
        var last = 1, col, f, fb, ie, qd, ob;
        var nd = 0, d0 = 0, d1 = 0, df0 = 0, df1 = 0;
        var lt = (opt & OPT_LIGHTS) != 0, opl = opal;
        var tri = mTri;
        var t0 = tri[0], t1 = tri[1], t2 = tri[2];
        for (k = M - 1; k >= 0; k--) {
            f = ((((rD[k] + rD[k + 1]) >> 1) - fog0) * fmul) >> 16;
            if (f < 0) { f = 0; } else if (f > 31) { f = 31; }
            fb = f << 5;
            ri = (camRow + k) & 31;
            a = fa[ri];
            b = fbb[ri];
            // walls, outside in, so nearer faces land on top
            if (k < lk) {
                j = ri << 4;
                qd = (k << 4) - j;
                i = j + rL[k];
                ie = j + a;
                while (i < ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q[i + qd]);
                    i++;
                }
                i = j + rR[k];
                ie = j + b;
                while (i >= ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q[i + qd]);
                    i--;
                }
            } else {
                j = ri << 3;
                qd = (k << 3) - j;
                i = j + (rL[k] >> 1);
                ie = j + (a >> 1);
                while (i < ie) {
                    col = pl[fb + cl2[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q2[i + qd]);
                    i++;
                }
                i = j + (rR[k] >> 1);
                ie = j + (b >> 1);
                while (i >= ie) {
                    col = pl[fb + cl2[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q2[i + qd]);
                    i--;
                }
            }
            // the whole floor of the strip is one quad
            col = pl[fb + fcc[ri]];
            if (col != last) { dc.setColor(col, 0); last = col; }
            j = k * 17;
            fq[0] = P[j + a]; fq[1] = P[j + b]; fq[2] = P[j + 17 + b]; fq[3] = P[j + 17 + a];
            dc.fillPolygon(fq);
            if (lt && rD[k] > 150) {
                // a pylon on each floor edge, standing on row line k
                p = rP[k];
                x0 = (p * 5) >> 12;
                y0 = (p * 30) >> 12;
                x = (y0 * sr) >> 10;
                y = (y0 * cr) >> 10;
                col = opl[(f << 3) + (((ri & 1) != 0) ? 7 : 1)];
                if (col != last) { dc.setColor(col, 0); last = col; }
                pt = P[j + a];
                t0[0] = pt[0] - x0; t0[1] = pt[1]; t1[0] = pt[0] + x0; t1[1] = pt[1];
                t2[0] = pt[0] - x; t2[1] = pt[1] - y;
                dc.fillPolygon(tri);
                pt = P[j + b];
                t0[0] = pt[0] - x0; t0[1] = pt[1]; t1[0] = pt[0] + x0; t1[1] = pt[1];
                t2[0] = pt[0] - x; t2[1] = pt[1] - y;
                dc.fillPolygon(tri);
            }
            if (so && k > 0) {
                ob = obs[ri];
                if (ob != 0) {
                    if (rD[k] >= 600 || (ob & 3) == 3) {
                        drawObj(dc, k, ob, f);
                        last = 1;
                    } else if (rD[k] > 150) {
                        // nearer than the ship: draw after it
                        if (nd == 0) { d0 = k; df0 = ob; } else { d1 = k; df1 = ob; }
                        nd++;
                    }
                }
            }
        }

        mT3 = System.getTimer();
        if (mStop == 3) { return false; }
        if (!so) { return false; }
        if (mState != ST_DEAD) { drawShip(dc); }
        if (nd > 1) { drawObj(dc, d1, df1, 0); }
        if (nd > 0) { drawObj(dc, d0, df0, 0); }
        drawParts(dc);
        return false;
    }

    function drawParts(dc) {
        if (mTime >= pUntil) { return; }
        var pl2 = pLife, px = pX, py = pY, a, b, col, last = 1;
        for (var i = 0; i < 8; i++) {
            a = pl2[i];
            if (a > 0) {
                col = (a > 500) ? 0xFFFFFF : ((a > 250) ? 0xFFD060 : 0xFF5030);
                if (col != last) { dc.setColor(col, 0); last = col; }
                b = (a > 400) ? 6 : 4;
                dc.fillRectangle(px[i] >> 4, py[i] >> 4, b, b);
            }
        }
    }

    //! The terrain at half resolution: strips two rows deep and cells two
    //! columns wide, about a third of the polygons and vertices of the full
    //! mesh. Strips hang on even world rows, so nothing swims as the camera
    //! advances. The strip the camera stands in is cut at the near plane:
    //! screen row 0 is its cross-section there, interpolated between the
    //! world rows behind and ahead.
    //! Projection and fill are two functions so neither carries the other's
    //! locals on the stack while objects are drawn.
    function halfProject(M) {
        var cr = fCr, sr = fSr, camx = fCamX, camy = fCamY, zf = fZf;
        var camRow = mCamRow;
        var h = hts, P = pts, cv = rcv;
        var rO = rowOff, rD = rowDz, rL = rowL, rR = rowR;
        var fa = rfa2, fbb = rfb2;
        var FPQ = mFPQ;
        var PXs = fPX << 15, PYs = fPY << 15;
        var e = camRow & 1;
        var sl0 = -((cv[camRow & 31] * zf) >> 9);
        var sl = sl0, off = 0, dz = 80;
        var j, k, a, b, x, pt, p, A, B, A9, B9, xa, ya, dA, dB, je, hd, hv, ri, rq, x0, y0;
        var cL, cR, pL, pR, vL, vR, lo, hi, pa, pb, lim, ctr;

        // shear and depth per row (needed by strips, objects and ship)
        rO[0] = 0; rD[0] = 80;
        sl += cv[camRow & 31];
        off = sl;
        dz = 512 - zf;
        if (dz < 80) { dz = 80; }
        rO[1] = off; rD[1] = dz;
        sl += cv[(camRow + 1) & 31];
        off += sl;
        dz = 1024 - zf;
        for (k = 2; k <= M; k++) {
            rO[k] = off; rD[k] = dz;
            sl += cv[(camRow + k) & 31];
            off += sl;
            dz += 512;
        }

        // ---- screen row 0: the near strip runs from world row camRow - e to
        // two rows on, and t is how far along it the near plane cuts
        rq = (camRow - e) & 31;
        ri = (rq + 2) & 31;
        var kf = 2 - e;
        var t = (80 + (e << 9) + zf) >> 2;
        if (t > 256) { t = 256; }
        lim = (rD[kf] * 490) >> 8;
        ctr = camx + rO[kf] + 4096;
        cL = ((ctr - lim) >> 9) - 1;
        if (cL < 0) { cL = 0; }
        cR = ((ctr + lim) >> 9) + 1;
        if (cR > 15) { cR = 15; }
        rL[0] = cL; rR[0] = cR;
        pL = cL; pR = cR;
        pa = fa[rq]; pb = fbb[rq];
        vL = (pa < cL) ? pa : cL;
        vR = cR + 1;
        if (pb > vR) { vR = pb; }
        vL &= -2;
        vR = (vR + 1) & -2;
        lo = (pb - pa <= 2) ? vR : pa;
        x = (e == 0) ? 0 : -sl0;
        x += ((rO[kf] - x) * t) >> 8;
        p = mNearP;
        A = (cr * p) >> 10;
        B = (sr * p) >> 10;
        A9 = A << 9; B9 = B << 9;
        x = -4096 - camx - x;
        x0 = PXs + x * A + camy * B;
        y0 = PYs - x * B + camy * A;
        dA = A9 << 1; dB = B9 << 1;
        hd = rq * 17;
        je = ri * 17;
        xa = x0 + vL * A9;
        ya = y0 - vL * B9;
        for (j = vL; j <= lo; j += 2) {
            hv = h[j + hd];
            hv += ((h[j + je] - hv) * t) >> 8;
            pt = P[j];
            pt[0] = (xa - hv * B) >> 15;
            pt[1] = (ya - hv * A) >> 15;
            xa += dA; ya -= dB;
        }
        if (lo < vR) {
            xa = x0 + pb * A9;
            ya = y0 - pb * B9;
            for (j = pb; j <= vR; j += 2) {
                hv = h[j + hd];
                hv += ((h[j + je] - hv) * t) >> 8;
                pt = P[j];
                pt[0] = (xa - hv * B) >> 15;
                pt[1] = (ya - hv * A) >> 15;
                xa += dA; ya -= dB;
            }
        }

        // ---- every other row beyond it
        var flatOrCull = (mOpt & (OPT_FLAT | OPT_CULL)) != 0;
        for (k = kf; k <= M; k += 2) {
            ri = (camRow + k) & 31;
            if (k + 2 <= M) {
                if (k >= 4) {
                    cL = 0; cR = 15;
                } else {
                    lim = (rD[k + 2] * 490) >> 8;
                    ctr = camx + rO[k + 2] + 4096;
                    cL = ((ctr - lim) >> 9) - 1;
                    if (cL < 0) { cL = 0; }
                    cR = ((ctr + lim) >> 9) + 1;
                    if (cR > 15) { cR = 15; }
                }
                rL[k] = cL; rR[k] = cR;
                vL = (cL < pL) ? cL : pL;
                vR = ((cR > pR) ? cR : pR) + 1;
                pL = cL; pR = cR;
                a = fa[ri]; b = fbb[ri];
                lo = (a > pa) ? a : pa;
                hi = (b < pb) ? b : pb;
                if (a < vL) { vL = a; }
                if (pa < vL) { vL = pa; }
                if (b > vR) { vR = b; }
                if (pb > vR) { vR = pb; }
            } else {
                vL = (pa < pL) ? pa : pL;
                vR = pR + 1;
                if (pb > vR) { vR = pb; }
                a = pa; b = pb;
                lo = pa; hi = pb;
            }
            vL &= -2;
            vR = (vR + 1) & -2;

            p = FPQ / rD[k];
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            A9 = A << 9; B9 = B << 9;
            x = -4096 - camx - rO[k];
            x0 = PXs + x * A + camy * B;
            y0 = PYs - x * B + camy * A;
            j = k * 17;
            hd = ri * 17 - j;
            if (k >= 6 && !flatOrCull) {
                // Far rows (k >= 6): strips beyond k=6 use 1 quad per wall (0..a, b..16).
                // Project only 0, 16 and the floor edges a, b (plus pa, pb if different).
                hv = h[j + hd]; pt = P[j];
                pt[0] = (x0 - hv * B) >> 15;
                pt[1] = (y0 - hv * A) >> 15;
                hv = h[j + 16 + hd]; pt = P[j + 16];
                pt[0] = (x0 + (A9 << 4) - hv * B) >> 15;
                pt[1] = (y0 - (B9 << 4) - hv * A) >> 15;
                if (a > 0) {
                    hv = h[j + a + hd]; pt = P[j + a];
                    pt[0] = (x0 + a * A9 - hv * B) >> 15;
                    pt[1] = (y0 - a * B9 - hv * A) >> 15;
                }
                if (pa > 0 && pa != a) {
                    hv = h[j + pa + hd]; pt = P[j + pa];
                    pt[0] = (x0 + pa * A9 - hv * B) >> 15;
                    pt[1] = (y0 - pa * B9 - hv * A) >> 15;
                }
                if (b < 16) {
                    hv = h[j + b + hd]; pt = P[j + b];
                    pt[0] = (x0 + b * A9 - hv * B) >> 15;
                    pt[1] = (y0 - b * B9 - hv * A) >> 15;
                }
                if (pb < 16 && pb != b) {
                    hv = h[j + pb + hd]; pt = P[j + pb];
                    pt[0] = (x0 + pb * A9 - hv * B) >> 15;
                    pt[1] = (y0 - pb * B9 - hv * A) >> 15;
                }
                if (k < 8) {
                    // Stitch transition row (k = 6 or 7) where Q8 (k=4/5) meets 1-quad wall (k=6/7).
                    var q0 = P[j], qa = P[j + a], qb = P[j + b], q16 = P[j + 16];
                    if (4 < a) {
                        pt = P[j + 4];
                        pt[0] = q0[0] + ((qa[0] - q0[0]) << 2) / a;
                        pt[1] = q0[1] + ((qa[1] - q0[1]) << 2) / a;
                    } else if (4 < pa) {
                        hv = h[j + 4 + hd]; pt = P[j + 4];
                        pt[0] = (x0 + (A9 << 2) - hv * B) >> 15;
                        pt[1] = (y0 - (B9 << 2) - hv * A) >> 15;
                    }
                    if (8 < a) {
                        pt = P[j + 8];
                        pt[0] = q0[0] + ((qa[0] - q0[0]) << 3) / a;
                        pt[1] = q0[1] + ((qa[1] - q0[1]) << 3) / a;
                    } else if (8 < pa) {
                        hv = h[j + 8 + hd]; pt = P[j + 8];
                        pt[0] = (x0 + (A9 << 3) - hv * B) >> 15;
                        pt[1] = (y0 - (B9 << 3) - hv * A) >> 15;
                    } else if (8 > b) {
                        pt = P[j + 8];
                        pt[0] = q16[0] + ((qb[0] - q16[0]) << 3) / (16 - b);
                        pt[1] = q16[1] + ((qb[1] - q16[1]) << 3) / (16 - b);
                    } else if (8 > pb) {
                        hv = h[j + 8 + hd]; pt = P[j + 8];
                        pt[0] = (x0 + (A9 << 3) - hv * B) >> 15;
                        pt[1] = (y0 - (B9 << 3) - hv * A) >> 15;
                    }
                    if (12 > b) {
                        pt = P[j + 12];
                        pt[0] = q16[0] + ((qb[0] - q16[0]) << 2) / (16 - b);
                        pt[1] = q16[1] + ((qb[1] - q16[1]) << 2) / (16 - b);
                    } else if (12 > pb) {
                        hv = h[j + 12 + hd]; pt = P[j + 12];
                        pt[0] = (x0 + 12 * A9 - hv * B) >> 15;
                        pt[1] = (y0 - 12 * B9 - hv * A) >> 15;
                    }
                }
            } else if (k >= 4 && !flatOrCull) {
                // Far rows (k >= 6) and transition row (k == 4 or 5): project
                // the 4-cell grid (0, 4, 8, 12, 16) plus floor-edge columns.
                dA = A9 << 2; dB = B9 << 2;
                xa = x0; ya = y0;
                je = j + 16;
                var jlo = j + lo, jhi = j + hi;
                while (j <= je) {
                    if (j <= jlo || j >= jhi) {
                        hv = h[j + hd];
                        pt = P[j];
                        pt[0] = (xa - hv * B) >> 15;
                        pt[1] = (ya - hv * A) >> 15;
                    }
                    xa += dA; ya -= dB;
                    j += 4;
                }
                j = k * 17;
                if ((a & 2) != 0) {
                    hv = h[j + a + hd]; pt = P[j + a];
                    pt[0] = (x0 + a * A9 - hv * B) >> 15;
                    pt[1] = (y0 - a * B9 - hv * A) >> 15;
                }
                if ((pa & 2) != 0 && pa != a) {
                    hv = h[j + pa + hd]; pt = P[j + pa];
                    pt[0] = (x0 + pa * A9 - hv * B) >> 15;
                    pt[1] = (y0 - pa * B9 - hv * A) >> 15;
                }
                if ((b & 2) != 0) {
                    hv = h[j + b + hd]; pt = P[j + b];
                    pt[0] = (x0 + b * A9 - hv * B) >> 15;
                    pt[1] = (y0 - b * B9 - hv * A) >> 15;
                }
                if ((pb & 2) != 0 && pb != b) {
                    hv = h[j + pb + hd]; pt = P[j + pb];
                    pt[0] = (x0 + pb * A9 - hv * B) >> 15;
                    pt[1] = (y0 - pb * B9 - hv * A) >> 15;
                }
                if (k < 6) {
                    // Stitch transition row (k = 4 or 5) onto the far Q8 edges
                    // so near Q4 quads meet them with zero T-junction cracks.
                    var p0, p1;
                    for (var c = 2; c <= 14; c += 4) {
                        if (c + 2 <= a || c - 2 >= b) {
                            p0 = P[j + c - 2]; p1 = P[j + c + 2]; pt = P[j + c];
                            pt[0] = (p0[0] + p1[0]) >> 1;
                            pt[1] = (p0[1] + p1[1]) >> 1;
                        } else if (c < pa || c > pb) {
                            hv = h[j + c + hd]; pt = P[j + c];
                            pt[0] = (x0 + c * A9 - hv * B) >> 15;
                            pt[1] = (y0 - c * B9 - hv * A) >> 15;
                        }
                    }
                }
            } else {
                if (hi - lo <= 2) { lo = vR; }
                dA = A9 << 1; dB = B9 << 1;
                je = j + lo;
                j += vL;
                xa = x0 + vL * A9;
                ya = y0 - vL * B9;
                while (j <= je) {
                    hv = h[j + hd];
                    pt = P[j];
                    pt[0] = (xa - hv * B) >> 15;
                    pt[1] = (ya - hv * A) >> 15;
                    xa += dA; ya -= dB;
                    j += 2;
                }
                if (lo < vR) {
                    j = k * 17;
                    je = j + vR;
                    j += hi;
                    xa = x0 + hi * A9;
                    ya = y0 - hi * B9;
                    while (j <= je) {
                        hv = h[j + hd];
                        pt = P[j];
                        pt[0] = (xa - hv * B) >> 15;
                        pt[1] = (ya - hv * A) >> 15;
                        xa += dA; ya -= dB;
                        j += 2;
                    }
                }
            }
            pa = a; pb = b;
        }
    }

    //! Fills what halfProject() laid out, back to front.
    //! @return the object nearer than the ship as k | (object << 5), or 0
    function halfFill(dc, M, opt) {
        var cr = fCr, sr = fSr, camRow = mCamRow;
        var P = pts, rD = rowDz, rL = rowL, rR = rowR;
        var fa = rfa2, fbb = rfb2;
        var i, j, k, a, b, x, y, pt, p, ri, x0, y0, cL, cR;
        var Q, Q2 = quads2, Q4 = quads4, Q8 = quads8, cl = cols4, pl = pal;
        var flat = (opt & OPT_FLAT) != 0, wp = mWall, wq, n;
        // Back-face cull. A wall quad whose corners run the wrong way round on
        // screen faces away, and a nearer face of the same ridge covers it.
        // The sign of its diagonals' cross product says which, and the
        // corners a quad shares with the next one are read once. Rows nearer
        // than one row's depth project too large for 32-bit products, so
        // strips starting there are drawn whole.
        var cull = (opt & OPT_CULL) != 0, ck, fo;
        var ax, ay, bx, by, cx, cy, dx, dy;
        var fcc = rfc2, obs = robj, fq = mFq;
        // the far edge is row M or M - 1 as the camera's row turns odd and
        // even, so the fog closes one row early
        mFogEnd += ((M - 1) * 512 - mFogEnd) >> 3;
        var fog0 = (mFogEnd * 3) / 10;
        var fmul = (31 << 16) / (mFogEnd - fog0);
        var last = 1, col, f, fb, ie, qd, ob, kn, near = 0;
        var objMax = mFogEnd - 300;
        var so = (opt & OPT_SHIP) != 0, lt = (opt & OPT_LIGHTS) != 0, opl = opal;
        var tri = mTri;
        var t0 = tri[0], t1 = tri[1], t2 = tri[2];
        k = M - 2;
        if (((camRow + k) & 1) != 0) { k--; }
        while (k >= -1) {
            // the strip from row k to k + 2; k is -1 for the near strip when
            // the camera's row is odd, and that one is drawn from row 0 to 1
            kn = (k < 0) ? 0 : k;
            f = ((((rD[kn] + rD[k + 2]) >> 1) - fog0) * fmul) >> 16;
            if (f < 0) { f = 0; } else if (f > 31) { f = 31; }
            fb = f << 5;
            ri = (camRow + k) & 31;
            a = fa[ri];
            b = fbb[ri];
            cL = rL[kn]; cR = rR[kn];
            if (flat) {
                // Each wall is one polygon in the colour of its middle cell:
                // along the near row out to the floor edge, back along the far.
                j = kn * 17;
                x = (k + 2) * 17;
                i = cL & -2;
                n = (a - i) >> 1;
                if (n > 0) {
                    col = pl[fb + cl[(ri << 3) + ((i + a) >> 2)]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    wq = wp[n];
                    ie = n * 2 + 1;
                    for (y = 0; y <= n; y++) {
                        wq[y] = P[j + i];
                        wq[ie - y] = P[x + i];
                        i += 2;
                    }
                    dc.fillPolygon(wq);
                }
                i = b;
                n = (cR >> 1) + 1 - (b >> 1);
                if (n > 0) {
                    col = pl[fb + cl[(ri << 3) + (((b >> 1) + (cR >> 1) + 1) >> 1)]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    wq = wp[n];
                    ie = n * 2 + 1;
                    for (y = 0; y <= n; y++) {
                        wq[y] = P[j + i];
                        wq[ie - y] = P[x + i];
                        i += 2;
                    }
                    dc.fillPolygon(wq);
                }
            } else if (k >= 6 && !cull) {
                // Farthest fogged strips: one convex quad per canyon wall (0..a, b..16).
                j = kn * 17;
                x = (k + 2) * 17;
                if (a > 0) {
                    col = pl[fb + cl[(ri << 3) + (a >> 2)]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    fq[0] = P[j]; fq[1] = P[j + a]; fq[2] = P[x + a]; fq[3] = P[x];
                    dc.fillPolygon(fq);
                }
                if (b < 16) {
                    var rc = (b + 14) >> 2;
                    if (rc > 7) { rc = 7; }
                    col = pl[fb + cl[(ri << 3) + rc]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    fq[0] = P[j + b]; fq[1] = P[j + 16]; fq[2] = P[x + 16]; fq[3] = P[x + b];
                    dc.fillPolygon(fq);
                }
            } else if (k >= 4 && !cull) {
                // Far LOD: pair wall cells into 4-cell-wide quads, with one
                // 2-cell quad next to the floor edge when it falls on an odd cell.
                j = ri << 3;
                var q8b = kn * 7 - j;
                qd = (kn << 3) - j;
                i = j;
                ie = j + (a >> 1);
                while (i + 2 <= ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q8[i + q8b]);
                    i += 2;
                }
                if (i < ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q4[i + qd]);
                }
                i = j + 7;
                ie = j + (b >> 1);
                while (i - 1 >= ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q8[i - 1 + q8b]);
                    i -= 2;
                }
                if (i >= ie) {
                    col = pl[fb + cl[i]];
                    if (col != last) { dc.setColor(col, 0); last = col; }
                    dc.fillPolygon(Q4[i + qd]);
                }
            } else {
                Q = (k < 0) ? Q2 : Q4;
                j = ri << 3;
                qd = (kn << 3) - j;
                ck = cull && rD[kn] >= 512;
                // n is the near row's vertex, n + fo the one beyond it
                fo = (k + 2 - kn) * 17;
                // walls, outside in, so nearer faces land on top
                i = j + (cL >> 1);
                ie = j + (a >> 1);
                if (ck && i < ie) {
                    n = kn * 17 + (cL & -2);
                    pt = P[n]; ax = pt[0]; ay = pt[1];
                    pt = P[n + fo]; dx = pt[0]; dy = pt[1];
                    while (i < ie) {
                        n += 2;
                        pt = P[n]; bx = pt[0]; by = pt[1];
                        pt = P[n + fo]; cx = pt[0]; cy = pt[1];
                        if ((cx - ax) * (dy - by) - (cy - ay) * (dx - bx) < 0) {
                            col = pl[fb + cl[i]];
                            if (col != last) { dc.setColor(col, 0); last = col; }
                            dc.fillPolygon(Q[i + qd]);
                        }
                        ax = bx; ay = by; dx = cx; dy = cy;
                        i++;
                    }
                } else {
                    while (i < ie) {
                        col = pl[fb + cl[i]];
                        if (col != last) { dc.setColor(col, 0); last = col; }
                        dc.fillPolygon(Q[i + qd]);
                        i++;
                    }
                }
                i = j + (cR >> 1);
                ie = j + (b >> 1);
                if (ck && i >= ie) {
                    n = kn * 17 + (cR & -2) + 2;
                    pt = P[n]; bx = pt[0]; by = pt[1];
                    pt = P[n + fo]; cx = pt[0]; cy = pt[1];
                    while (i >= ie) {
                        n -= 2;
                        pt = P[n]; ax = pt[0]; ay = pt[1];
                        pt = P[n + fo]; dx = pt[0]; dy = pt[1];
                        if ((cx - ax) * (dy - by) - (cy - ay) * (dx - bx) < 0) {
                            col = pl[fb + cl[i]];
                            if (col != last) { dc.setColor(col, 0); last = col; }
                            dc.fillPolygon(Q[i + qd]);
                        }
                        bx = ax; by = ay; cx = dx; cy = dy;
                        i--;
                    }
                } else {
                    while (i >= ie) {
                        col = pl[fb + cl[i]];
                        if (col != last) { dc.setColor(col, 0); last = col; }
                        dc.fillPolygon(Q[i + qd]);
                        i--;
                    }
                }
            }
            col = pl[fb + fcc[ri]];
            if (col != last) { dc.setColor(col, 0); last = col; }
            j = kn * 17;
            x = (k + 2) * 17;
            fq[0] = P[j + a]; fq[1] = P[j + b]; fq[2] = P[x + b]; fq[3] = P[x + a];
            dc.fillPolygon(fq);
            if (lt && k > 0 && rD[k] > 150) {
                // a pylon on each floor edge, standing on row line k
                p = mFPQ / rD[k];
                x0 = (p * 5) >> 12;
                y0 = (p * 30) >> 12;
                x = (y0 * sr) >> 10;
                y = (y0 * cr) >> 10;
                col = opl[(f << 3) + (((ri & 2) != 0) ? 7 : 1)];
                if (col != last) { dc.setColor(col, 0); last = col; }
                pt = P[j + a];
                t0[0] = pt[0] - x0; t0[1] = pt[1]; t1[0] = pt[0] + x0; t1[1] = pt[1];
                t2[0] = pt[0] - x; t2[1] = pt[1] - y;
                dc.fillPolygon(tri);
                pt = P[j + b];
                t0[0] = pt[0] - x0; t0[1] = pt[1]; t1[0] = pt[0] + x0; t1[1] = pt[1];
                t2[0] = pt[0] - x; t2[1] = pt[1] - y;
                dc.fillPolygon(tri);
            }
            if (so) {
                // objects stand on every row line, so two to a strip (unrolled)
                i = k + 1;
                if (i > 0) {
                    ob = obs[(camRow + i) & 31];
                    if (ob != 0) {
                        var di = rD[i];
                        if (di <= objMax) {
                            if (di >= 600 || (ob & 3) == 3) {
                                drawObj(dc, i, ob, f);
                                last = 1;
                            } else if (di > 150) {
                                near = i | (ob << 5);
                            }
                        }
                    }
                }
                if (k > 0) {
                    ob = obs[(camRow + k) & 31];
                    if (ob != 0) {
                        var dk = rD[k];
                        if (dk <= objMax) {
                            if (dk >= 600 || (ob & 3) == 3) {
                                drawObj(dc, k, ob, f);
                                last = 1;
                            } else if (dk > 150) {
                                near = k | (ob << 5);
                            }
                        }
                    }
                }
            }
            k -= 2;
        }
        return near;
    }

    //! Spire, crystal or boost pad standing on row line k.
    function drawObj(dc, k, ob, f) {
        var dz = rowDz[k];
        if (dz > mFogEnd - 300) { return; }
        var t = ob & 3;
        var cr = fCr, sr = fSr, PX = fPX, PY = fPY, FPQ = mFPQ;
        var ri = (mCamRow + k) & 31;
        var xv = ((ob >> 2) - 1024) * 8 - fCamX - rowOff[k];
        var yb = rfl[ri] - fCamY;
        var fb = f * 8;
        var op = opal;
        var p, b, A, B;

        if (t == 1) {
            var tri = mTri;
            var t0 = tri[0], t1 = tri[1], t2 = tri[2];
            // pyramid: front face plus whichever side faces the camera
            b = yb + (130 + ((ri * 37) & 63)) * 8;
            p = FPQ / dz;
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            var ax = PX + ((xv * A - b * B) >> 15);
            var ay = PY - ((xv * B + b * A) >> 15);
            if (dz > 1800) {
                var bx = PX + ((xv * A - yb * B) >> 15);
                var by = PY - ((xv * B + yb * A) >> 15);
                var dx = (176 * A) >> 15;
                var dy = (176 * B) >> 15;
                t0[0] = ax; t0[1] = ay;
                t1[0] = bx - dx; t1[1] = by + dy;
                t2[0] = bx + dx; t2[1] = by - dy;
                dc.setColor(op[fb], 0);
                dc.fillPolygon(tri);
                return;
            }
            p = FPQ / (dz - 88);
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            var bx = PX + ((xv * A - yb * B) >> 15);
            var by = PY - ((xv * B + yb * A) >> 15);
            var dx = (176 * A) >> 15;
            var dy = (176 * B) >> 15;
            var flx = bx - dx, fly = by + dy;
            var frx = bx + dx, fry = by - dy;
            t0[0] = ax; t0[1] = ay;
            if (xv > 0) {
                t1[0] = flx + (dx >> 2); t1[1] = fly - (dy >> 2) - (dx >> 3);
                t2[0] = flx; t2[1] = fly;
                dc.setColor(op[fb + 1], 0);
            } else {
                t1[0] = frx - (dx >> 2); t1[1] = fry + (dy >> 2) - (dx >> 3);
                t2[0] = frx; t2[1] = fry;
                dc.setColor(op[fb + 2], 0);
            }
            dc.fillPolygon(tri);
            t1[0] = flx; t1[1] = fly;
            t2[0] = frx; t2[1] = fry;
            dc.setColor(op[fb], 0);
            dc.fillPolygon(tri);
        } else if (t == 2) {
            var yc = yb + 272 + ((sinT[((mTime >> 3) + ri * 40) & 255] * 24) >> 10);
            p = FPQ / dz;
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            var sx = PX + ((xv * A - yc * B) >> 15);
            var sy = PY - ((xv * B + yc * A) >> 15);
            var q = mQd;
            var q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
            var vx = -(184 * B) >> 15;
            var vy = -(184 * A) >> 15;
            var hx = (128 * A) >> 15;
            var hy = -(128 * B) >> 15;
            if (dz > 1400) {
                q0[0] = sx + vx; q0[1] = sy + vy;
                q1[0] = sx + hx; q1[1] = sy + hy;
                q2[0] = sx - vx; q2[1] = sy - vy;
                q3[0] = sx - hx; q3[1] = sy - hy;
                dc.setColor(op[fb + 4], 0);
                dc.fillPolygon(q);
                return;
            }
            // spinning crystal: two shaded facets separated by a rotating front ridge
            var th = ((mTime >> 2) + ri * 29) & 63;
            var u = (th - 32) * 30;
            var mx = sx + ((hx * u) >> 10);
            var my = sy + ((hy * u) >> 10);
            q0[0] = sx + vx; q0[1] = sy + vy;
            q1[0] = mx; q1[1] = my;
            q2[0] = sx - vx; q2[1] = sy - vy;
            q3[0] = sx - hx; q3[1] = sy - hy;
            dc.setColor(op[fb + ((th < 24) ? 3 : 4)], 0);
            dc.fillPolygon(q);
            q3[0] = sx + hx; q3[1] = sy + hy;
            dc.setColor(op[fb + ((th < 40) ? 5 : 4)], 0);
            dc.fillPolygon(q);
        } else {
            // boost pad lying across the strip beyond row k
            var q = mQd;
            var q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
            var tri = mTri;
            var t0 = tri[0], t1 = tri[1], t2 = tri[2];
            var xv1 = xv + rowOff[k] - rowOff[k + 1];
            var y0 = yb + 8;
            var y1 = rfl[(ri + 1) & 31] - fCamY + 8;
            p = FPQ / dz;
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            var cx0 = PX + ((xv * A - y0 * B) >> 15);
            var cy0 = PY - ((xv * B + y0 * A) >> 15);
            var dx0 = (272 * A) >> 15;
            var dy0 = (272 * B) >> 15;
            p = FPQ / rowDz[k + 1];
            A = (cr * p) >> 10;
            B = (sr * p) >> 10;
            var cx1 = PX + ((xv1 * A - y1 * B) >> 15);
            var cy1 = PY - ((xv1 * B + y1 * A) >> 15);
            var dx1 = (272 * A) >> 15;
            var dy1 = (272 * B) >> 15;
            q0[0] = cx0 - dx0; q0[1] = cy0 + dy0;
            q1[0] = cx0 + dx0; q1[1] = cy0 - dy0;
            q2[0] = cx1 + dx1; q2[1] = cy1 - dy1;
            q3[0] = cx1 - dx1; q3[1] = cy1 + dy1;
            dc.setColor(op[fb + 6], 0);
            dc.fillPolygon(q);
            dx0 = (dx0 * 141) >> 8;
            dy0 = (dy0 * 141) >> 8;
            t0[0] = cx0 - dx0; t0[1] = cy0 + dy0;
            t1[0] = cx0 + dx0; t1[1] = cy0 - dy0;
            t2[0] = cx1; t2[1] = cy1;
            dc.setColor(op[fb + 7], 0);
            dc.fillPolygon(tri);
        }
    }

    function buildSunSprite() {
        try {
            var bmp = Graphics.createBufferedBitmap({:width => 130, :height => 112}).get();
            var bd = bmp.getDc();
            bd.setColor(0, Graphics.COLOR_TRANSPARENT);
            bd.clear();
            bd.setColor(0xF4806A, 0);
            bd.fillCircle(65, 65, 64);
            bd.setColor(0xFFA878, 0);
            bd.fillCircle(65, 65, 48);
            bd.setColor(0xFFECB0, 0);
            bd.fillCircle(65, 65, 34);
            mSunBmp = bmp;
            var bb = Graphics.createBufferedBitmap({:width => 28, :height => 28}).get();
            var bbd = bb.getDc();
            bbd.setColor(0, Graphics.COLOR_TRANSPARENT);
            bbd.clear();
            bbd.setColor(0xFF9040, 0);
            bbd.fillCircle(14, 14, 13);
            bbd.setColor(0xFFDC96, 0);
            bbd.fillCircle(14, 14, 9);
            mBoostBmp = bb;
        } catch (e) {
            mSunBmp = null;
        }
    }

    function buildShipSprite(idx) {
        if (idx > 0 && mShipBmps == null) { return; }
        if (mShipBmps == null) {
            mShipBmps = new [11];
            mShipEx = zeros(11);
            mShipEy = zeros(11);
        }
        var bank = (idx - 5) * 0.2;
        var sw = mShipW, sh = mShipH;
        var ox = sw / 2, oy = mShipCy;
        var F = mF * 1.0;
        var by0 = -46.0;
        var fy0 = -75.0;
        var roll = bank * 0.26;
        var crf = Math.cos(roll), srf = Math.sin(roll);
        var ro = -bank * 0.8;
        var ya = bank * 0.3;
        var cp = Math.cos(ro), sp = Math.sin(ro), cy = Math.cos(ya), sy = Math.sin(ya);
        var p0 = F / 150.0;
        var bcx = (-by0 * srf) * p0;
        var bcy = -(by0 * crf) * p0;
        var v = shipV, sx = mSx, sy2 = mSy;
        var i, x, y, z, x1, y1, xv, yv, p;
        for (i = 0; i < 10; i++) {
            if (i < 6) { x = v[i * 3]; y = v[i * 3 + 1]; z = v[i * 3 + 2]; }
            else if (i == 6) { x = 0.0; y = -1.0; z = -19.0; }
            else { x = v[(i - 7) * 3]; y = 0.0; z = v[(i - 7) * 3 + 2]; }
            x1 = x * cp - y * sp;
            y1 = x * sp + y * cp;
            xv = x1 * cy + z * sy;
            yv = (i < 7) ? (by0 + y1) : fy0;
            p = F / (150.0 - x1 * sy + z * cy);
            sx[i] = ox + ((xv * crf - yv * srf) * p - bcx).toNumber();
            sy2[i] = oy + (-(xv * srf + yv * crf) * p - bcy).toNumber();
        }
        mShipEx[idx] = sx[6] - ox;
        mShipEy[idx] = sy2[6] - oy;
        try {
            var bmp = Graphics.createBufferedBitmap({:width => sw, :height => sh}).get();
            var bd = bmp.getDc();
            bd.setColor(0, Graphics.COLOR_TRANSPARENT);
            bd.clear();
            bd.setAntiAlias(true);
            var tri = mTri;
            var t0 = tri[0], t1 = tri[1], t2 = tri[2];
            // Bake shadow right into the ship sprite
            t0[0] = sx[7]; t0[1] = sy2[7];
            t1[0] = sx[8]; t1[1] = sy2[8];
            t2[0] = sx[9]; t2[1] = sy2[9];
            bd.setColor(0x0A0D24, 0);
            bd.fillPolygon(tri);
            var fc = shipF, nm = shipN, sp2 = shipPal;
            var a, b, c, nx, ny, nz, l;
            for (i = 0; i < 8; i++) {
                a = fc[i * 3]; b = fc[i * 3 + 1]; c = fc[i * 3 + 2];
                if ((sx[b] - sx[a]) * (sy2[c] - sy2[a]) - (sy2[b] - sy2[a]) * (sx[c] - sx[a]) > 0) {
                    nx = nm[i * 3]; ny = nm[i * 3 + 1]; nz = nm[i * 3 + 2];
                    x1 = nx * cp - ny * sp;
                    y1 = nx * sp + ny * cp;
                    l = (x1 * cy + nz * sy) * -0.5 + y1 * 0.75 + (nz * cy - x1 * sy) * -0.43;
                    l = (i == 4 || i == 5) ? 1 : (1.5 + l * 6.0).toNumber();
                    if (l < 0) { l = 0; } else if (l > 7) { l = 7; }
                    t0[0] = sx[a]; t0[1] = sy2[a];
                    t1[0] = sx[b]; t1[1] = sy2[b];
                    t2[0] = sx[c]; t2[1] = sy2[c];
                    bd.setColor(sp2[l], 0);
                    bd.fillPolygon(tri);
                }
            }
            // Bake idle cyan thruster glow into the ship sprite
            bd.setAntiAlias(false);
            bd.setColor(0x2A9AC0, 0);
            bd.fillCircle(sx[6], sy2[6], 8);
            bd.setColor(0x96F0FF, 0);
            bd.fillCircle(sx[6], sy2[6], 5);
            mShipBmps[idx] = bmp;
        } catch (e) {
            mShipBmps = null;
        }
    }

    //! Draws the ship from its pre-rendered 3D bank sprite (hull + shadow + thruster),
    //! falling back to live 3D when tracing.
    function drawShip(dc) {
        var zq = fZf + 600;
        var k = zq >> 9;
        var off = rowOff[k] + (((rowOff[k + 1] - rowOff[k]) * (zq & 511)) >> 9);
        if (mShipBmps != null && !mNoBmp) {
            var bx = (mShipX * 8).toNumber() - fCamX - off;
            var by = (mShipY * 8).toNumber() - fCamY;
            var sp = mShipP;
            var A = (fCr * sp) >> 10;
            var B = (fSr * sp) >> 10;
            var cx = fPX + ((bx * A - by * B) >> 15);
            var cy = fPY - ((bx * B + by * A) >> 15);
            mShipSX = cx;
            mShipSY = cy - 18;
            if (mInvuln > 0.0 && ((mTime >> 6) & 1) == 0) { return; }
            var idx = (mBank * 5.0 + 5.5).toNumber();
            if (idx < 0) { idx = 0; } else if (idx > 10) { idx = 10; }
            dc.drawBitmap(cx - (mShipW >> 1), cy - mShipCy, mShipBmps[idx]);
            if (mBoosting) {
                var ex = cx + mShipEx[idx];
                var ey = cy + mShipEy[idx];
                if (mBoostBmp != null) {
                    dc.drawBitmap(ex - 14, ey - 14, mBoostBmp);
                } else {
                    var r = 9 + ((mTime >> 4) & 1);
                    dc.setAntiAlias(false);
                    dc.setColor(0xFF9040, 0);
                    dc.fillCircle(ex, ey, r + 3);
                    dc.setColor(0xFFDC96, 0);
                    dc.fillCircle(ex, ey, r);
                    dc.setAntiAlias(true);
                }
            }
            return;
        }
        drawShipLive(dc, off);
    }

    function drawShipLive(dc, off) {
        var bx = (mShipX * 8 - fCamX - off) / 8.0;
        var by = mShipY - fCamY / 8.0;
        var F = mF * 1.0;
        var crf = fCr / 1024.0, srf = fSr / 1024.0;
        var PX = fPX, PY = fPY;
        var ro = -mBank * 0.8;
        var ya = mBank * 0.3;
        var cp = Math.cos(ro), sp = Math.sin(ro), cy = Math.cos(ya), sy = Math.sin(ya);
        var v = shipV, sx = mSx, sy2 = mSy;
        var i, x, y, z, x1, y1, xv, yv, p;
        var fy = rfl[mShipRow & 31] / 8.0 + 1.0 - fCamY / 8.0;
        // 0..5 hull, 6 engine, 7..9 shadow (nose and wing tips dropped to the floor)
        for (i = 0; i < 10; i++) {
            if (i < 6) { x = v[i * 3]; y = v[i * 3 + 1]; z = v[i * 3 + 2]; }
            else if (i == 6) { x = 0.0; y = -1.0; z = -19.0; }
            else { x = v[(i - 7) * 3]; y = 0.0; z = v[(i - 7) * 3 + 2]; }
            x1 = x * cp - y * sp;
            y1 = x * sp + y * cp;
            xv = bx + x1 * cy + z * sy;
            yv = (i < 7) ? by + y1 : fy;
            p = F / (150.0 - x1 * sy + z * cy);
            sx[i] = PX + ((xv * crf - yv * srf) * p).toNumber();
            sy2[i] = PY - ((xv * srf + yv * crf) * p).toNumber();
        }
        mShipSX = sx[3];
        mShipSY = sy2[3];

        var tri = mTri;
        var t0 = tri[0], t1 = tri[1], t2 = tri[2];
        t0[0] = sx[7]; t0[1] = sy2[7];
        t1[0] = sx[8]; t1[1] = sy2[8];
        t2[0] = sx[9]; t2[1] = sy2[9];
        dc.setColor(0x0A0D24, 0);
        dc.fillPolygon(tri);

        // blink while invulnerable
        if (mInvuln > 0.0 && ((mTime >> 6) & 1) == 0) { return; }

        var fc = shipF, nm = shipN, sp2 = shipPal;
        var a, b, c, nx, ny, nz, l;
        for (i = 0; i < 8; i++) {
            a = fc[i * 3]; b = fc[i * 3 + 1]; c = fc[i * 3 + 2];
            if ((sx[b] - sx[a]) * (sy2[c] - sy2[a]) - (sy2[b] - sy2[a]) * (sx[c] - sx[a]) > 0) {
                nx = nm[i * 3]; ny = nm[i * 3 + 1]; nz = nm[i * 3 + 2];
                x1 = nx * cp - ny * sp;
                y1 = nx * sp + ny * cp;
                // light from above, left and behind the camera
                l = (x1 * cy + nz * sy) * -0.5 + y1 * 0.75 + (nz * cy - x1 * sy) * -0.43;
                l = (i == 4 || i == 5) ? 1 : (1.5 + l * 6.0).toNumber();
                if (l < 0) { l = 0; } else if (l > 7) { l = 7; }
                t0[0] = sx[a]; t0[1] = sy2[a];
                t1[0] = sx[b]; t1[1] = sy2[b];
                t2[0] = sx[c]; t2[1] = sy2[c];
                dc.setColor(sp2[l], 0);
                dc.fillPolygon(tri);
            }
        }

        // engine
        var r = mBoosting ? 9 : 5;
        r += (mTime >> 4) & 1;
        dc.setAntiAlias(false);
        dc.setColor(mBoosting ? 0xFF9040 : 0x2A9AC0, 0);
        dc.fillCircle(sx[6], sy2[6], r + 3);
        dc.setColor(mBoosting ? 0xFFDC96 : 0x96F0FF, 0);
        dc.fillCircle(sx[6], sy2[6], r);
        dc.setAntiAlias(true);
    }

    // -------------------------------------------------------------------- hud

    //! Centred text through a bitmap. On the watch one drawText costs 2.4 ms
    //! and drawing a small bitmap 0.15 ms, so a string is drawn into slot k's
    //! bitmap when it changes and the bitmap is what each frame draws.
    //! `sh` is a drop shadow colour d pixels down and right, or -1 for none.
    function txt(dc, k, y, font, str, color, sh, d) {
        var x = mW / 2;
        var j = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var b = mTxB[k];
        if (b == null && !mTxOff && !mNoBmp) {
            try {
                b = Graphics.createBufferedBitmap({:width => mTxW[k], :height => dc.getFontHeight(font) + 8}).get();
                mTxB[k] = b;
                mTxS[k] = null;
                if (DIAGNOSTICS) {
                    System.println("#M text bitmap " + k + " " + b.getWidth() + "x" + b.getHeight()
                        + " heap=" + System.getSystemStats().usedMemory);
                }
            } catch (e) {
                mTxOff = true;
            }
        }
        if (b != null && !mNoBmp) {
            var w = b.getWidth(), h = b.getHeight();
            if (!str.equals(mTxS[k])) {
                mTxS[k] = null;
                if (dc.getTextWidthInPixels(str, font) <= w - 8) {
                    var bd = b.getDc();
                    bd.setColor(color, Graphics.COLOR_TRANSPARENT);
                    bd.clear();
                    if (sh != -1) {
                        bd.setColor(sh, -1);
                        bd.drawText(w / 2 + d, h / 2 + d, font, str, j);
                        bd.setColor(color, -1);
                    }
                    bd.drawText(w / 2, h / 2, font, str, j);
                    mTxS[k] = str;
                }
            }
            if (mTxS[k] != null) {
                dc.drawBitmap(x - w / 2, y - h / 2, b);
                return;
            }
        }
        // no bitmap, or the string is too wide for it
        if (sh != -1) {
            dc.setColor(sh, -1);
            dc.drawText(x + d, y + d, font, str, j);
        }
        dc.setColor(color, -1);
        dc.drawText(x, y, font, str, j);
    }

    //! Centred text with a dark drop shadow so it reads over any terrain.
    function label(dc, y, font, str, color) {
        var x = mW / 2;
        var j = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(0x0A0620, -1);
        dc.drawText(x + 2, y + 2, font, str, j);
        dc.setColor(color, -1);
        dc.drawText(x, y, font, str, j);
    }

    function hud(dc) {
        var w = mW, h = mH, cx = w / 2;
        var st = mState;

        if (st != ST_TITLE) {
            if (mBoosting) {
                dc.setColor(0xA8ECFF, -1);
                dc.setPenWidth(2);
                var st2 = sinT;
                var a0 = (mFrame * 73) & 255;
                for (var i = 0; i < 3; i++) {
                    var a = (a0 + i * 83) & 255;
                    var c = st2[(a + 64) & 255], s = st2[a];
                    dc.drawLine(fPX + ((c * 130) >> 10), fPY + ((s * 130) >> 10),
                                fPX + ((c * 300) >> 10), fPY + ((s * 300) >> 10));
                }
                dc.setPenWidth(1);
            }
            if (mFlash > 0.0) {
                dc.setColor(0xFF2040, 0);
                dc.fillRectangle(0, 0, w, 16);
                dc.fillRectangle(0, h - 16, w, 16);
            }
            if (mArcBmps != null && !mNoBmp) {
                var ab = mArcBmps;
                var aw = mArcW, ay = mArcY, ah = mArcH;
                var lh = (mEnergy * ah).toNumber();
                if (lh > ah) { lh = ah; } else if (lh < 0) { lh = 0; }
                if (lh < ah) {
                    dc.setClip(0, ay, aw, ah - lh);
                    dc.drawBitmap(0, ay, ab[0]);
                }
                if (lh > 0) {
                    dc.setClip(0, ay + ah - lh, aw, lh);
                    dc.drawBitmap(0, ay, ab[mBoosting ? 2 : 1]);
                }
                var rh = ((mSpeed - 300.0) * ah * 0.0008695652).toNumber();
                if (rh > ah) { rh = ah; } else if (rh < 0) { rh = 0; }
                var rx = w - aw;
                if (rh < ah) {
                    dc.setClip(rx, ay, aw, ah - rh);
                    dc.drawBitmap(rx, ay, ab[3]);
                }
                if (rh > 0) {
                    dc.setClip(rx, ay + ah - rh, aw, rh);
                    dc.drawBitmap(rx, ay, ab[4]);
                }
                dc.clearClip();
            } else {
                if ((mOpt & OPT_AA) != 0) { dc.setAntiAlias(true); }
                dc.setPenWidth(7);
                var r = cx - 9;
                dc.setColor(0x2A3050, -1);
                dc.drawArc(cx, h / 2, r, Graphics.ARC_CLOCKWISE, 210, 150);
                dc.drawArc(cx, h / 2, r, Graphics.ARC_COUNTER_CLOCKWISE, 330, 30);
                var e = (mEnergy * 60).toNumber();
                if (e > 60) { e = 60; }
                if (e >= 1) {
                    dc.setColor(mBoosting ? 0xFFE090 : 0x40E0FF, -1);
                    dc.drawArc(cx, h / 2, r, Graphics.ARC_CLOCKWISE, 210, 210 - e);
                }
                e = ((mSpeed - 300.0) * 60 / 1150.0).toNumber();
                if (e > 60) { e = 60; }
                if (e >= 1) {
                    dc.setColor(0xFF5E8A, -1);
                    dc.drawArc(cx, h / 2, r, Graphics.ARC_COUNTER_CLOCKWISE, 330, (330 + e) % 360);
                }
                dc.setPenWidth(1);
                dc.setAntiAlias(false);
            }

            if (mShldBmps != null && !mNoBmp) {
                var si = mShield;
                if (si < 0) { si = 0; } else if (si > 3) { si = 3; }
                dc.drawBitmap(cx - 38, h - 46, mShldBmps[si]);
            } else {
                for (var i = 0; i < 3; i++) {
                    dc.setColor(i < mShield ? 0x50E8FF : 0x2A3050, 0);
                    dc.fillCircle(cx + (i - 1) * 26, h - 36, 8);
                }
            }
            if (mDigs != null && !mNoBmp) {
                var n = mScore;
                var digs = mDigs, dws = mDigW, ds = mSx;
                var cnt = 0, tw = 0;
                if (n <= 0) {
                    ds[0] = 0; cnt = 1; tw = dws[0];
                } else {
                    while (n > 0 && cnt < 7) {
                        var d = n % 10;
                        ds[cnt] = d;
                        tw += dws[d];
                        cnt++;
                        n /= 10;
                    }
                }
                var dx = (w - tw) >> 1;
                var dy = ((h * 10) / 100) - ((mDigH + 4) >> 1);
                for (var di = cnt - 1; di >= 0; di--) {
                    var d = ds[di];
                    dc.drawBitmap(dx - 2, dy, digs[d]);
                    dx += dws[d];
                }
            } else {
                var sc = mScoreStr;
                if ((mFrame & 3) != 0 && mTxS[0] != null) { sc = mTxS[0]; }
                txt(dc, 0, (h * 10) / 100, Graphics.FONT_SMALL, sc, 0xFFFFFF, -1, 0);
            }
            if (mMult > 1) { txt(dc, 1, (h * 18) / 100, Graphics.FONT_XTINY, mMultStr, 0x5CFFB0, -1, 0); }
        }

        if (st == ST_TITLE) {
            txt(dc, 4, (h * 26) / 100, Graphics.FONT_LARGE, "RIFT RUNNER", 0xFFFFFF, 0xFF4080, 3);
            txt(dc, 5, (h * 36) / 100, Graphics.FONT_XTINY, "BEST " + mBest, 0xFFC890, 0x0A0620, 2);
            if (((mTime >> 9) & 1) == 0) {
                txt(dc, 6, (h * 76) / 100, Graphics.FONT_SMALL, "PRESS START", 0xFFFFFF, 0x0A0620, 2);
            }
            txt(dc, 7, (h * 86) / 100, Graphics.FONT_XTINY, "HOLD UP: OPTIONS", 0x9FE8FF, 0x0A0620, 2);
        } else if (st == ST_PAUSE) {
            label(dc, (h * 44) / 100, Graphics.FONT_LARGE, "PAUSED", 0xFFFFFF);
            label(dc, (h * 56) / 100, Graphics.FONT_XTINY, "START resume  BACK quit", 0x9FE8FF);
        } else if (st == ST_DEAD && mDeadT > 1.2) {
            label(dc, (h * 37) / 100, Graphics.FONT_LARGE, "WRECKED", 0xFF4080);
            label(dc, (h * 49) / 100, Graphics.FONT_MEDIUM, mScoreStr, 0xFFFFFF);
            label(dc, (h * 58) / 100, Graphics.FONT_XTINY, mNewBest ? "NEW BEST" : "BEST " + mBest, 0xFFC890);
            label(dc, (h * 66) / 100, Graphics.FONT_XTINY, "START to retry", 0x9FE8FF);
        }
        drawSpeaker(dc);

        if (mShowStats) {
            txt(dc, 2, (h * 92) / 100, Graphics.FONT_XTINY, mStatStr, 0xFFFF80, -1, 0);
            txt(dc, 3, (h * 64) / 100, Graphics.FONT_XTINY, mStat2, 0xFFFF80, -1, 0);
        }
    }
}
