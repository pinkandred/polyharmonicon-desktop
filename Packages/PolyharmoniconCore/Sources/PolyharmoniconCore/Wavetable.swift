import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(Accelerate)
import Accelerate
#endif

// =====================================================================================
// Polyharmonicon V4 — Wavetable foundation
// Phase 1 (audio render), Phase 3 (band-limiting), Phase 4 (library data model),
// plus the Phase 2 drawing→cycle conversion helper.
// Aesthetics untouched: this file is pure data/DSP, no views.
// =====================================================================================

/// Fixed single-cycle resolution for every frame (drawn or curated).
public let kWavetableFrameLen = 2048
/// Variable frame count per table (locked: 2…4 frames — Christopher).
public let kWavetableMinFrames = 2
public let kWavetableMaxFrames = 4

// MARK: - Persistent / serializable model (Phase 4)

/// One wavetable: 2…4 single-cycle frames, each `kWavetableFrameLen` band-limited samples.
/// Codable so it persists in UserDefaults (the global library) and embeds into a ProjectSnapshot.
public struct Wavetable: Codable, Identifiable, Equatable {
    public var id: Int
    public var name: String                 // auto-named "Table 01", "Table 02", … (rename in system menu)
    public var frames: [[Float]]            // 2…4 frames
    public var isCurated: Bool              // shipped reference table (reference-only — not editable)
    public var dateDrawn: Double?           // epoch seconds; nil for curated

    public var frameCount: Int { frames.count }
    public init(id: Int, name: String, frames: [[Float]], isCurated: Bool, dateDrawn: Double?) {
        self.id = id; self.name = name; self.frames = frames; self.isCurated = isCurated; self.dateDrawn = dateDrawn
    }
}

// MARK: - Audio-thread render data (Phase 1)

/// Immutable, flattened frame data referenced from the render callback. Built once on the main
/// thread from a `Wavetable`; once constructed it is read-only, so playback needs no locks/allocs
/// (V4 spec: "Wavetable frames are immutable once band-limited; no locking needed on playback").
public final class WavetableData {
    public let bands: [[Float]]             // 8 octave bands, each flattened: frameCount * frameLen
    public let frameCount: Int
    public let frameLen: Int
    public let mask: Int

    public init(_ wt: Wavetable) {
        let len = wt.frames.first?.count ?? kWavetableFrameLen
        let fc = max(1, wt.frames.count)
        
        // Octave-band cutoffs corresponding to frequency ranges
        let cutoffs = [220, 110, 55, 27, 13, 6, 3, 1]
        var tempBands = [[Float]]()
        tempBands.reserveCapacity(cutoffs.count)
        
        for cutoff in cutoffs {
            var flat = [Float]()
            flat.reserveCapacity(fc * len)
            for f in wt.frames {
                var g = f
                if g.count != len {
                    if g.count < len {
                        g.append(contentsOf: repeatElement(0, count: len - g.count))
                    } else {
                        g = Array(g.prefix(len))
                    }
                }
                let limited = WavetableDSP.bandlimit(g, maxHarmonic: cutoff)
                flat.append(contentsOf: limited)
            }
            if flat.isEmpty { flat = [Float](repeating: 0, count: len) }
            tempBands.append(flat)
        }
        
        self.bands = tempBands
        self.frameCount = fc
        self.frameLen = len
        
        let isPowerOfTwo = (len >= 4) && ((len & (len - 1)) == 0)
        self.mask = isPowerOfTwo ? (len - 1) : -1
    }

    /// Bilinear lookup: `phase` 0…1 across one cycle, `scan` 0…1 across all frames.
    /// Dynamic band-selection based on voice frequency to eliminate aliasing.
    @inline(__always) public func sample(phase: Double, scan: Double, freq: Double) -> Double {
        let bandIdx: Int
        if freq < 100.0       { bandIdx = 0 }
        else if freq < 200.0  { bandIdx = 1 }
        else if freq < 400.0  { bandIdx = 2 }
        else if freq < 800.0  { bandIdx = 3 }
        else if freq < 1600.0 { bandIdx = 4 }
        else if freq < 3200.0 { bandIdx = 5 }
        else if freq < 6400.0 { bandIdx = 6 }
        else                  { bandIdx = 7 }
        
        let samples = bands[bandIdx]
        
        let pf = phase * Double(frameLen)
        let ip = Int(pf)
        let i0 = mask >= 0 ? (ip & mask) : (ip % frameLen)
        let i1 = mask >= 0 ? ((i0 + 1) & mask) : ((i0 + 1) % frameLen)
        let fr = Float(pf - Double(ip))
        
        let s = min(max(scan, 0), 1) * Double(frameCount - 1)
        let f0 = Int(s)
        let f1 = min(f0 + 1, frameCount - 1)
        let ff = Float(s - Double(f0))
        
        let a0 = f0 * frameLen, a1 = f1 * frameLen
        let va = samples[a0 + i0] * (1.0 - fr) + samples[a0 + i1] * fr
        let vb = samples[a1 + i0] * (1.0 - fr) + samples[a1 + i1] * fr
        return Double(va * (1.0 - ff) + vb * ff)
    }
}

// MARK: - Band-limited analog waveforms (subtractive engine)

/// Per-harmonic amplitudes for the subtractive engine's four shapes. AudioKit's
/// Table(.sawtooth)/(.square) are a naive ramp and a naive ±1 step — they alias hard
/// and read as digital harshness. Building the same shapes additively through the
/// wavetable mip pipeline makes them alias-free by construction. The rounding term
/// mimics a VCO's finite slew rate: high harmonic NUMBERS roll off gently (−3 dB at
/// the 96th), softening waveform corners the way analog circuits do.
private func analogHarmonics(_ type: Int) -> [Float] {
    let n = 256                      // mip cutoffs top out at 220 harmonics
    var h = [Float](repeating: 0, count: n)
    for k in 1...n {
        let round = 1.0 / (1.0 + pow(Double(k) / 96.0, 2)).squareRoot()
        switch type {
        case 0:                      // saw: all harmonics, 1/k
            h[k - 1] = Float(round / Double(k))
        case 1:                      // square: odd harmonics, 1/k
            h[k - 1] = k % 2 == 1 ? Float(round / Double(k)) : 0
        case 2:                      // triangle: odd harmonics, 1/k², alternating sign
            h[k - 1] = k % 2 == 1 ? Float((k % 4 == 1 ? 1.0 : -1.0) / (Double(k) * Double(k))) : 0
        default:                     // sine
            h[k - 1] = k == 1 ? 1 : 0
        }
    }
    return h
}

/// Immutable mip tables for saw/square/triangle/sine — built once, read lock-free on
/// the audio thread (same contract as every other WavetableData).
public let analogTables: [WavetableData] = (0...3).map { t in
    WavetableData(Wavetable(id: -1000 - t, name: "",
                            frames: [WavetableDSP.additiveFrame(analogHarmonics(t))],
                            isCurated: true, dateDrawn: nil))
}

// MARK: - DSP: band-limiting (Phase 3) + frame construction + drawing conversion (Phase 2)

public enum WavetableDSP {
    /// Locked v4 simplification: keep only the first `cutoffHarmonic` harmonics of a single cycle,
    /// zeroing everything above. This is the "fixed cutoff" band-limit — it removes the sharp-edge /
    /// pencil-jitter content that seeds aliasing. Per-pitch mip-mapping is deferred to v5.
    /// (≈8 kHz at a ~36 Hz reference fundamental; tune by ear on-device.)
    public static let cutoffHarmonic = 220

    /// FFT → zero harmonics above the cutoff → IFFT. Requires a power-of-two length.
    public static func bandlimit(_ cycle: [Float], maxHarmonic: Int = cutoffHarmonic) -> [Float] {
        let n = cycle.count
        guard n >= 4, (n & (n - 1)) == 0 else { return cycle }
#if canImport(Accelerate)
        let log2n = vDSP_Length(log2(Float(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return cycle }
        defer { vDSP_destroy_fftsetup(setup) }
        let half = n / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var out = cycle

        out.withUnsafeMutableBufferPointer { obuf in
            real.withUnsafeMutableBufferPointer { rbuf in
                imag.withUnsafeMutableBufferPointer { ibuf in
                    var split = DSPSplitComplex(realp: rbuf.baseAddress!, imagp: ibuf.baseAddress!)
                    obuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cptr in
                        vDSP_ctoz(cptr, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

                    // Packed real-FFT layout: real[0]=DC, imag[0]=Nyquist, bin k = harmonic k.
                    let keep = max(1, min(maxHarmonic, half - 1))
                    for k in (keep + 1)..<half { rbuf[k] = 0; ibuf[k] = 0 }
                    ibuf[0] = 0                                    // drop the Nyquist term

                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                    var scale = Float(1.0 / Double(2 * n))         // zrip round-trip scales by 2n
                    vDSP_vsmul(rbuf.baseAddress!, 1, &scale, rbuf.baseAddress!, 1, vDSP_Length(half))
                    vDSP_vsmul(ibuf.baseAddress!, 1, &scale, ibuf.baseAddress!, 1, vDSP_Length(half))
                    obuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cptr in
                        vDSP_ztoc(&split, 1, cptr, 2, vDSP_Length(half))
                    }
                }
            }
        }
        return out
#else
        return portableBandlimit(cycle, maxHarmonic: maxHarmonic)
#endif
    }

    /// Same operation as the vDSP path above (keep harmonics 1…maxHarmonic, drop DC-adjacent
    /// Nyquist and everything higher) via a plain radix-2 FFT, for platforms without Accelerate.
    static func portableBandlimit(_ cycle: [Float], maxHarmonic: Int) -> [Float] {
        let n = cycle.count
        var re = cycle.map { Double($0) }
        var im = [Double](repeating: 0, count: n)
        fft(&re, &im, inverse: false)
        let keep = max(1, min(maxHarmonic, n / 2 - 1))
        for k in 0..<n {
            let h = min(k, n - k)                       // harmonic index of bin k (mirrored half)
            if h > keep || h == n / 2 { re[k] = 0; im[k] = 0 }
        }
        fft(&re, &im, inverse: true)
        return re.map { Float($0 / Double(n)) }
    }

    static func fft(_ re: inout [Double], _ im: inout [Double], inverse: Bool) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = 2 * Double.pi / Double(len) * (inverse ? 1 : -1)
            let wr = cos(ang), wi = sin(ang)
            var i = 0
            while i < n {
                var cr = 1.0, ci = 0.0
                for k in 0..<(len / 2) {
                    let a = i + k, b = i + k + len / 2
                    let tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                    let nr = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = nr
                }
                i += len
            }
            len <<= 1
        }
    }

    /// Centre (remove DC) and peak-normalize a cycle to ±1.
    public static func conditioned(_ cycle: [Float]) -> [Float] {
        guard !cycle.isEmpty else { return cycle }
        var f = cycle
        let mean = f.reduce(0, +) / Float(f.count)
        for i in f.indices { f[i] -= mean }
        let peak = f.reduce(0) { max($0, abs($1)) }
        if peak > 1e-6 { let g = 1.0 / peak; for i in f.indices { f[i] *= g } }
        return f
    }

    /// Additive single cycle from per-harmonic amplitudes (harmonic 1 = fundamental). Inherently
    /// band-limited; used to build the curated set.
    public static func additiveFrame(_ harmonics: [Float], len: Int = kWavetableFrameLen) -> [Float] {
        var f = [Float](repeating: 0, count: len)
        for i in 0..<len {
            let ph = 2.0 * Double.pi * Double(i) / Double(len)
            var s = 0.0
            for (h, amp) in harmonics.enumerated() where amp != 0 {
                s += Double(amp) * sin(Double(h + 1) * ph)
            }
            f[i] = Float(s)
        }
        return conditioned(f)
    }

    // MARK: Phase 2 — convert pencil strokes into one raw cycle (NOT yet band-limited).

    /// Rasterize stroke paths (canvas coords) into a `len`-sample cycle in [-1, 1].
    /// x → time (0…1 across the canvas width), y → amplitude (top = +1, bottom = −1).
    /// Columns with no ink are linearly interpolated from their neighbours; the result is smoothed
    /// (jitter low-pass), DC-centred and normalized. Band-limiting happens later (Phase 3, on finish).
    public static func cycleFromStrokes(_ strokes: [[CGPoint]], width: CGFloat, height: CGFloat,
                                 len: Int = kWavetableFrameLen) -> [Float] {
        guard width > 0, height > 0 else { return [Float](repeating: 0, count: len) }
        var amp = [Float](repeating: .nan, count: len)            // NaN = no ink yet in this column
        func plot(_ x: CGFloat, _ y: CGFloat) {
            let col = Int((x / width) * CGFloat(len - 1))
            guard col >= 0, col < len else { return }
            let a = Float(1.0 - 2.0 * (y / height))               // top=+1, bottom=-1
            amp[col] = amp[col].isNaN ? a : (amp[col] + a) * 0.5  // average overlapping ink
        }
        for stroke in strokes {
            guard let first = stroke.first else { continue }
            var prev = first
            plot(prev.x, prev.y)
            for p in stroke.dropFirst() {
                // densify the segment so no column is skipped
                let dx = p.x - prev.x, dy = p.y - prev.y
                let steps = max(1, Int(max(abs(dx), abs(dy))))
                for s in 1...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    plot(prev.x + dx * t, prev.y + dy * t)
                }
                prev = p
            }
        }
        // Fill empty columns by linear interpolation between known neighbours.
        var lastKnown = -1
        for i in 0..<len where !amp[i].isNaN {
            if lastKnown >= 0 && i - lastKnown > 1 {
                let a0 = amp[lastKnown], a1 = amp[i]
                for j in (lastKnown + 1)..<i {
                    let t = Float(j - lastKnown) / Float(i - lastKnown)
                    amp[j] = a0 + (a1 - a0) * t
                }
            } else if lastKnown < 0 && i > 0 {
                for j in 0..<i { amp[j] = amp[i] }                // lead-in flat
            }
            lastKnown = i
        }
        if lastKnown < 0 { return [Float](repeating: 0, count: len) }   // nothing drawn
        for j in (lastKnown + 1)..<len { amp[j] = amp[lastKnown] }       // trail-out flat

        // Smooth (3-tap moving average ×2) to tame pencil jitter, then condition.
        for _ in 0..<2 {
            var out = amp
            for i in 0..<len {
                let a = amp[(i - 1 + len) % len], b = amp[i], c = amp[(i + 1) % len]
                out[i] = (a + b + c) / 3
            }
            amp = out
        }
        return conditioned(amp)
    }
}

// MARK: - Curated set (shipped with v4) — reference-only

public enum CuratedWavetables {
    /// Hand-curated tables. IDs 1…99 are reserved for curated; drawn tables start at 100.
    /// v12 grew the set from 8 to 16 — seedWavetableLibraryIfNeeded appends any ids an
    /// existing library is missing, so old installs pick the new ones up without losing state.
    public static func build() -> [Wavetable] {
        func saw(_ n: Int, rolloff: Float = 1) -> [Float] {
            var h = [Float](); for k in 1...n { h.append(powf(rolloff, Float(k)) / Float(k)) }; return h
        }
        func square(_ n: Int) -> [Float] {
            var h = [Float](repeating: 0, count: n)
            var k = 1; while k <= n { h[k - 1] = 1.0 / Float(k); k += 2 }; return h
        }
        func pulse(_ n: Int, duty: Float) -> [Float] {
            var h = [Float](); for k in 1...n { h.append(abs(sinf(Float.pi * Float(k) * duty)) / Float(k)) }; return h
        }
        func formant(_ centers: [Int], width: Float, n: Int) -> [Float] {
            var h = [Float](repeating: 0, count: n)
            for k in 1...n {
                var a: Float = 0
                for c in centers { a += expf(-powf(Float(k - c) / width, 2)) }
                h[k - 1] = a / Float(k).squareRoot()
            }
            return h
        }
        func A(_ harmonics: [Float]) -> [Float] { WavetableDSP.additiveFrame(harmonics) }

        var tables: [Wavetable] = []
        func add(_ id: Int, _ name: String, _ frames: [[Float]]) {
            tables.append(Wavetable(id: id, name: name, frames: frames, isCurated: true, dateDrawn: nil))
        }

        add(1, "Classic Sine", [ A([1]), A([1, 0, 0.18, 0, 0.06]) ])
        add(2, "Bright Saw",   [ A(saw(64)), A(saw(64, rolloff: 0.93)), A(saw(20)) ])
        add(3, "Hollow Square",[ A(square(63)), A(pulse(63, duty: 0.30)), A(pulse(63, duty: 0.12)) ])
        add(4, "Vocal",        [ A(formant([3, 7], width: 2.0, n: 48)),
                                 A(formant([5, 11], width: 2.2, n: 48)),
                                 A(formant([8, 16], width: 2.6, n: 48)) ])
        add(5, "Pluck",        [ A(saw(48)), A([1, 0.6, 0.4, 0.25, 0.15, 0.08]), A([1, 0.25, 0.08]) ])
        add(6, "Pad",          [ A([1, 0.5, 0.33, 0.25, 0.2]), A([1, 0, 0.5, 0, 0.33, 0, 0.25]),
                                 A([1, 0.7, 0.5, 0.35, 0.25, 0.18, 0.12]) ])
        // Seeded, not Float.random: this table used to come out differently on every launch (measured in wave_lab `tables`).
        // The amplitudes are the same kind of draw (0.2…0.5 per harmonic), now the same draw every time.
        var buzz: UInt64 = 0xB522E1
        func buzzAmp() -> Float { buzz = buzz &* 6364136223846793005 &+ 1442695040888963407; return 0.2 + 0.3 * Float(buzz >> 40) / Float(1 << 24) }
        add(7, "Buzzy",        [ A(Array(repeating: 0.4, count: 40)),
                                 A((1...48).map { _ in buzzAmp() }) ])
        add(8, "Wavy",         [ A([1, 0.0, 0.5, 0.7, 0.0, 0.3, 0.4]),
                                 A([1, 0.4, 0.0, 0.6, 0.2, 0.0, 0.5, 0.3]) ])

        // ---- v12 additions (ids 9…16): wider sound-design range, still additive/band-limited ----

        // saw spectrum with a gaussian resonance riding on top — scanning sweeps the peak up
        // like oscillator hard-sync.
        func peaked(_ center: Float, width: Float, floor flr: Float, n: Int) -> [Float] {
            (1...n).map { k in
                let kf = Float(k)
                return flr / kf + 1.2 * expf(-powf((kf - center) / width, 2)) / kf.squareRoot()
            }
        }

        add(9,  "PWM",      [ A(pulse(64, duty: 0.50)), A(pulse(64, duty: 0.30)),
                              A(pulse(64, duty: 0.15)), A(pulse(64, duty: 0.06)) ])
        add(10, "Organ",    [ A([1, 0.9, 0.6, 0.5, 0, 0.4, 0, 0.3]),
                              A([1, 0.4, 0.9, 0.2, 0, 0.55, 0, 0.2]),
                              A([1, 0.15, 0.05, 0.4, 0, 0.1]) ])
        add(11, "Glass",    [ A([1, 0, 0, 0.55, 0, 0, 0.4, 0, 0, 0.3, 0, 0, 0.22]),
                              A([1, 0, 0.4, 0, 0, 0.5, 0, 0, 0.28, 0, 0, 0.18]),
                              A([1, 0.2, 0, 0.3, 0, 0, 0.15]) ])
        add(12, "Growl",    [ A(peaked(2,  width: 2.5, floor: 0.30, n: 48)),
                              A(peaked(5,  width: 2.5, floor: 0.30, n: 48)),
                              A(peaked(9,  width: 2.5, floor: 0.30, n: 48)),
                              A(peaked(14, width: 2.5, floor: 0.30, n: 48)) ])
        add(13, "Sync",     [ A(peaked(2,  width: 1.6, floor: 0.15, n: 64)),
                              A(peaked(6,  width: 1.6, floor: 0.15, n: 64)),
                              A(peaked(12, width: 1.8, floor: 0.15, n: 64)),
                              A(peaked(20, width: 2.2, floor: 0.15, n: 64)) ])
        add(14, "Warm Sub", [ A([1, 0.28, 0.10, 0.04]), A([1, 0.12, 0.03]) ])
        add(15, "Metal",    [ A([1, 0, 0, 0, 0.7, 0, 0, 0, 0.55, 0, 0, 0, 0.4, 0, 0, 0, 0.3]),
                              A([1, 0, 0, 0, 0, 0.65, 0, 0, 0, 0, 0.45, 0, 0, 0, 0, 0.3]) ])
        add(16, "Air",      [ A(formant([1, 22], width: 5.0, n: 48)),
                              A(formant([1, 14], width: 4.0, n: 48)),
                              A(formant([1, 8],  width: 3.0, n: 48)) ])
        // ids 17…28: the WAVE-voice set (WaveTables.swift)
        tables.append(contentsOf: WaveFactorySet.build())
        return tables
    }
}
