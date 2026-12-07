import Foundation

// ============================================================
//  REVERSE — buffered echoes that approach backwards, arriving on purpose. linux/DELAY_DSP_RESEARCH.md §6.
//
//  Causality: a sound can only be reversed after it has been heard, so the effect has to buffer first. The engine keeps a
//  continuous history and cuts it into capture windows [B, B+W). When a window is complete (at E = B+W) it is played back
//  from its LAST sample to its first, over W + X samples (X extra samples = the fade-out/crossfade zone, read from before B).
//  Consecutive windows overlap by X samples and are cross-faded equal-power, so there is no seam, hole or click.
//
//  What lands where (this is the musical point):
//    · a sound at source time s inside window k is heard (reversed) at 2E − 1 − s. Its onset — the climax of the reversed
//      swell — lands at the mirror image of s about E. A sound ON the grid at B lands exactly 2W later, on the grid again;
//      with W a whole number of grid divisions, EVERY on-grid onset lands on the grid (measured, delay_lab `reverse`).
//    · the fade-out sits AFTER the climax (the extra X samples come from before B), so the onset is not windowed away.
//    · latency is therefore honest but not constant: the delay between a sound and its reversed image is 2(E − s) ∈ (0, 2W];
//      the first reversed sound a window can produce appears at E (immediately after the window closes).
//  Synchronised operation snaps window boundaries to the sequencer's grid (anchor from the render-thread clock); a W / tempo
//  change takes effect at the next window start — the window already capturing is never cut short.
//  FBACK: the reversed output recirculates through a forward delay of one window (a feed-forward comb on the output), so the
//  echoes of a swell are swells too (every repeat reversed, on the grid), instead of alternating reversed/forward.
//  WIDTH staggers the right channel's windows by up to W/2 (decorrelated, two overlapping reversed streams).
// ============================================================

struct DLRevWin {
    var on = false
    var start = 0          // absolute sample at which playback starts
    var rd0 = 0            // absolute index of the first source sample read (the newest of the segment)
    var len = 0            // W + X
    var x = 1              // fade length
}

struct DLRevChan {
    let buf: UnsafeMutablePointer<Float>
    let mask: Int
    var w0 = DLRevWin(), w1 = DLRevWin()
    var capE = Int.max      // end of the window now capturing (playback of it starts there)
    var capW = 0, capX = 1
    var off = 0             // stagger offset currently applied to this channel's window timeline (samples)
    var started = false
    var fb: DLRing
    var fbLP = DLOnePole()
    var toneLo = DLBiquad(), toneHi = DLBiquad()
    init(mem: RVMemory, n: Int) { buf = mem.floats(n); mask = n - 1; fb = DLRing(mem, capacity: n - 16) }
    mutating func reset() {
        buf.update(repeating: 0, count: mask + 1); fb.clear()
        w0 = DLRevWin(); w1 = DLRevWin(); capE = Int.max; started = false; off = 0; fbLP.reset(); toneLo.reset(); toneHi.reset()
    }
}

final class DLReverseEngine: PHDelayEngine {
    let sr: Double
    let mem = RVMemory()
    let n: Int
    var cL: DLRevChan, cR: DLRevChan
    var own = 0                                       // absolute sample count of this engine
    var wS: Float = 0, widthS: Float = 0, fbS: Float = 0, toneS: Float = 0.5
    var coefTone: Float = -9

    init(sampleRate: Double) {
        sr = max(8000, sampleRate)
        n = rvPow2(Int(sr * 5.6))
        cL = DLRevChan(mem: mem, n: n); cR = DLRevChan(mem: mem, n: n)
        super.init()
    }
    override func reset() { cL.reset(); cR.reset(); own = 0; wS = 0; coefTone = -9 }
    override var latencySamples: Int { 0 }          // none fixed: see the header — an event's reversed image is 2(E − s) away

    override func process(ctx: DLContext, P: (FXParam) -> Double,
                          inL: UnsafePointer<Float>, inR: UnsafePointer<Float>,
                          wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>, frames: Int) {
        let wSec = DLMap.timeSeconds(mode: "reverse2", knob: P(.time), synced: ctx.synced, bpm: ctx.bpm)
        let Wd = max(64.0, wSec * sr)
        let b = rvClamp(P(.blend), 0, 100) / 100
        let Xd = min(Wd * 0.5, max(0.003 * sr, Wd * (0.04 + 0.46 * b * b)))
        let ck: Float = 0.3
        dlSmooth(&widthS, Float(rvClamp(P(.width), 0, 100) / 100), ck)
        dlSmooth(&fbS, Float(rvClamp(P(.fback), 0, 100) / 100) * 0.9, ck)
        dlSmooth(&toneS, Float(rvClamp(P(.tone), 0, 100) / 100), ck)
        let tt = Double(toneS) * 2 - 1
        if abs(Float(tt) - coefTone) > 0.01 {
            coefTone = Float(tt)
            cL.toneLo.lowShelf(200, -tt * 5, sr); cL.toneHi.highShelf(3500, tt * 7, sr)
            cR.toneLo.lowShelf(200, -tt * 5, sr); cR.toneHi.highShelf(3500, tt * 7, sr)
        }
        let fbK = DLOnePole.k(7500, sr)
        let snap = ctx.synced
        // absolute-clock mapping: own count ↔ the render clock
        let offset = Int(ctx.music.sampleTime) - own
        let anchorOwn = Double(Int(ctx.music.gridAnchor) - offset)
        let stag = Double(widthS) * 0.5 * Wd
        let ringFB = DLLab.reverseRingFeedback
        let fbG = fbS
        let Wi = Int(Wd.rounded()), Xi = max(1, Int(Xd.rounded()))
        for i in 0..<frames {
            let a = own + i
            let xl = inL[i], xr = inR[i]
            let rl = step(&cL, a, xl, Wd, Wi, Xi, snap, anchorOwn, 0, fbG, fbK, ringFB)
            let rr = step(&cR, a, xr, Wd, Wi, Xi, snap, anchorOwn, stag, fbG, fbK, ringFB)
            wetL[i] = dlGuard(cL.toneHi.run(cL.toneLo.run(rl)))
            wetR[i] = dlGuard(cR.toneHi.run(cR.toneLo.run(rr)))
        }
        own += frames
    }

    /// One sample of one channel: capture bookkeeping, window spawn, overlap-add of the active reversed windows, recirculation.
    @inline(__always)
    private func step(_ c: inout DLRevChan, _ a: Int, _ x: Float, _ Wd: Double, _ Wi: Int, _ Xi: Int, _ snap: Bool,
                      _ anchor: Double, _ stagger: Double, _ fbG: Float, _ fbK: Float, _ ringFB: Bool) -> Float {
        // start capturing: the first window begins now (or on the grid)
        if !c.started {
            c.started = true
            let b0 = snap ? Int((anchor + stagger + ceil((Double(a) - anchor - stagger) / Wd) * Wd).rounded()) : a
            c.capW = Wi; c.capX = Xi; c.capE = b0 + Wi
            if !snap { c.off = Int(stagger.rounded()); c.capE += c.off }      // free-running: the stagger is an offset of the first window
        }
        // the capture window closes: its reversed playback starts now; the next capture window opens
        if a == c.capE {
            let win = DLRevWin(on: true, start: a, rd0: a - 1, len: c.capW + c.capX, x: c.capX)
            if !c.w0.on { c.w0 = win } else if !c.w1.on { c.w1 = win } else { c.w0 = c.w1; c.w1 = win }
            // next window: latch the current W/X; on the grid, B' = next multiple of W at or after E (+ the stagger offset)
            var b1 = a
            if snap { b1 = Int((anchor + stagger + ceil((Double(a) - anchor - stagger - 0.5) / Wd) * Wd).rounded()) }
            c.capW = Wi; c.capX = Xi; c.capE = max(a + 1, b1 + Wi)
            if !snap {                                                       // free-running: move toward the requested stagger by lengthening / shortening the next window
                let want = Int(stagger.rounded())
                let d = max(-Wi / 2, min(Wi / 2, want - c.off))
                c.capE += d; c.off += d
            }
        }
        // write the input (plus, in the lab's alternative mode, the recirculated wet)
        var inp = x
        if ringFB { inp += c.fb.read(1) * fbG }
        c.buf[a & c.mask] = inp
        // overlap-add the active windows
        var y: Float = 0
        if c.w0.on { y += DLReverseEngine.sample(&c.w0, a, c.buf, c.mask) }
        if c.w1.on { y += DLReverseEngine.sample(&c.w1, a, c.buf, c.mask) }
        if !c.w0.on && c.w1.on { c.w0 = c.w1; c.w1 = DLRevWin() }
        // recirculation: a feed-forward comb of one window on the output
        var out = y
        if !ringFB && fbG > 0.0005 {
            let d = Double(max(2, c.capW))
            let fbv = c.fbLP.lp(c.fb.read(min(d, Double(c.mask - 8))), fbK)
            out += fbv * fbG
        }
        c.fb.push(rvFlush(out))
        return out
    }

    @inline(__always)
    private static func sample(_ w: inout DLRevWin, _ a: Int, _ buf: UnsafeMutablePointer<Float>, _ mask: Int) -> Float {
        let j = a - w.start
        if j >= w.len { w.on = false; return 0 }
        var g: Float = 1
        if j < w.x { g = sinf(Float.pi * 0.5 * Float(j + 1) / Float(w.x + 1)) }
        let k = w.len - 1 - j
        if k < w.x { g *= sinf(Float.pi * 0.5 * Float(k + 1) / Float(w.x + 1)) }
        return buf[(w.rd0 - j) & mask] * g
    }
}
