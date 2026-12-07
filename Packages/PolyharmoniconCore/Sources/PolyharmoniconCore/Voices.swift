import Foundation

public struct SubOscParams {
    public init() {}
    public var type: Int = 0
    public var octMult: Double = 1.0
    public var detune: Double = 1.0
    public var cutoff: Double = 0.6
    public var resonance: Double = 0.2
    public var attack: Double = 0.01
    public var decay: Double = 0.5
    public var sustain: Double = 0.4
    public var release: Double = 0.4
    // ---- v4 wavetable engine ----
    public var oscType: Int = 0            // 0 = subtractive (band-limited saw/sq/tri/sine), 1 = wavetable
    public var scan: Double = 0            // wavetable scan position 0…1 (morph across frames)
    public var wt: WavetableData? = nil    // immutable flattened frames (audio-thread safe; nil => subtractive)
    // ---- v12 wavetable sound-design ----
    public var unison: Double = 0          // 0…1 spread macro: two detuned/scan-offset side voices
    public var wtMotion: Double = 0        // −1…+1 scan travel depth (triangle away from the scan position)
    public var wtMotionHz: Double = 0.35   // scan travel rate
    // ---- WAVE voice (WaveVoice.swift, voiceModel 2) ----
    public var wb: WaveBank? = nil         // immutable band-limited bank (nil => classic WavetableData path)
    public var wvScanEnv: Double = 0       // −1…1: scan contour depth (SCAN ENV), decays on the filter-envelope clock
    public var wvVelScan: Double = 0       // 0…1: velocity → start position and sweep depth (VEL>SCAN)
    public var wvCharacter: Double = 0     // 0…1: liquid → stepped (CHARACTER)
    public var wvMotionRatio: Double = 0   // > 0: MOTION runs at audio rate, at this ratio of the note's pitch
    // ---- v9 sample playback ----
    public var sampleBuffer: [Float]? = nil
    public var sampleRate: Double = 44100
    public var sampleRootMidi: Int = 60
    public var sampleTrimStart: Int = 0
    public var sampleTrimEnd: Int = 0
    // ---- FILT page: filter envelope + velocity routing ----
    // The old behavior (cutoff always decayed to 10% of the knob over the amp decay) is exactly
    // these defaults, so patches that predate the FILT page sound unchanged.
    public var fenvOct: Double = -3.3219280948873623   // octaves the sweep travels from the knob (log2(0.1))
    public var fenvDecay: Double = -1                  // sweep time in seconds; < 0 = follow this osc's amp decay
    public var velToFilt: Double = 0                   // 0…1: how much velocity scales the sweep depth
    public var velToAmp: Double = 1                    // 0…1: velocity → VCA amount (1 = full legacy scaling)
    // ---- SUB voice model (AnalogVoice.swift). 0 = classic (every project saved before it existed), 1 = analog.
    public var voiceModel: Int = 0
    public var drive: Double = 0.5                     // analog: mixer level into the ladder (DRIVE, 0…1)
    public var vcoDetune: Double = 0                   // analog: spread of the chain's VCO pair (DETUNE, 0…1; 0 = one VCO)
    public var vcoLevel: Double = 1                    // analog: VCO level into the mixer (lab / self-oscillation tests)
}

public struct TriggerReq {
    public init(freq: Double = 0, level: Double = 1, track: Int = 0,
                p1: SubOscParams = SubOscParams(), p2: SubOscParams = SubOscParams(),
                gateId: Int = 0, pan: Float = 0, diagnosticImpulseID: Int64 = 0) {
        self.freq = freq; self.level = level; self.track = track; self.p1 = p1; self.p2 = p2
        self.gateId = gateId; self.pan = pan; self.diagnosticImpulseID = diagnosticImpulseID
    }
    public var freq: Double = 0
    public var level: Double = 1
    public var track: Int = 0
    public var p1 = SubOscParams()
    public var p2 = SubOscParams()
    public var gateId: Int = 0            // 0 = one-shot (auto-release); >0 = held (sustains until noteOff)
    public var pan: Float = 0             // SPREAD: this note's stereo offset (−1…1), 0 = centre (legacy)
    // Diagnostic-only marker. It rides the same TriggerReq as a normal note.
    public var diagnosticImpulseID: Int64 = 0
}

public struct SubState {
    public init() {}
    public var p = SubOscParams() {
        didSet {
            samplePlayhead = Double(p.sampleTrimStart)
            sampleActive = p.sampleBuffer != nil
            // Live filter tracks the patch at note assign; SOUND-page sweeps then update it in
            // flight (see setTrackFilter) so a held note follows the cutoff/resonance knobs.
            liveCutoff = p.cutoff
            liveRes = p.resonance
            // v12 unison: precompute the side-voice detune ratio / gains once per note
            // (this didSet runs at note assign, not per sample — pow is fine here).
            wvLive = WaveLive(p)
            if p.oscType == 1 && p.unison > 0.01 {
                let cents = 4.0 + p.unison * 26.0            // 4…30 cents per side
                uRatio = pow(2.0, cents / 1200.0)
                uGain = 0.45 + 0.30 * p.unison
                uNorm = 1.0 / (1.0 + 2.0 * uGain * uGain).squareRoot()
                uScanOff = 0.08 * p.unison                   // sides scan slightly apart: shimmer
            } else {
                uGain = 0
            }
        }
    }
    public var freq = 0.0
    public var phase = 0.0
    public var noteFreq = 0.0          // analog voice: the played note (keyboard CV) before octave/detune
    public var an = AnalogChain()      // analog voice: the chain's circuit state
    // Filter cutoff/resonance actually rendered. Seeded from p at note assign, but a live SOUND-page
    // filter sweep overwrites these on sounding voices so the change is heard on held notes, not only
    // the next trigger. (p.cutoff/p.resonance stay as the captured patch snapshot.)
    public var liveCutoff = 0.6
    public var liveRes = 0.2
    // Effective filter-env depth in octaves, resolved at note assign: p.fenvOct scaled by
    // velocity per p.velToFilt (soft notes sweep less when VEL>FLT is up).
    public var fenvEff = -3.3219280948873623
    public var samplePlayhead = 0.0
    public var sampleActive = false
    public var total = 0.0
    public var curSR: Double = 48000
    // ---- v12 wavetable unison + scan motion state ----
    public var uPh1 = 0.31         // side-voice phases offset from the centre so attacks don't comb
    public var uPh2 = 0.67
    public var uRatio = 1.0
    public var uGain = 0.0
    public var uNorm = 1.0
    public var uScanOff = 0.0
    public var uSideLP: Float = 0  // one-pole state for the stereo-side path (tracks the ladder cutoff)
    public var wtTime = 0.0        // note-relative clock for the scan-motion triangle
    // ---- WAVE voice state (voiceModel 2) ----
    public var wv = WaveChain()
    public var wvLive = WaveLive()
    public var noteVel = 1.0       // the note's velocity (0…1), for VEL>SCAN
    // ---- analog drift: pitch wanders a few cents like a warm VCO (temperature, not vibrato) ----
    public var driftRatio = 1.0    // applied to osc freq in the render loop (never to sample playback)
    public var driftCents = 0.0
    public var driftTarget = 0.0
    public var driftCenter = 0.0   // fixed per-chain offset (A/B sit slightly apart, like two real VCOs)
    public var driftSeed: UInt64 = 0x9E3779B97F4A7C15
    public var driftCountdown = 0

    @inline(__always) private mutating func driftRand() -> Double {
        driftSeed ^= driftSeed << 13; driftSeed ^= driftSeed >> 7; driftSeed ^= driftSeed << 17
        return Double(driftSeed & 0xFFFFFF) / Double(0xFFFFFF)
    }

    /// Block-rate drift update: re-aim every 0.4…2 s, glide there over ~600 ms.
    public mutating func updateDrift(frames: Int, sr: Double) {
        driftCountdown -= frames
        if driftCountdown <= 0 {
            driftTarget = (driftRand() * 2 - 1) * 2.2          // ±2.2 cents around the centre
            driftCountdown = Int((0.4 + driftRand() * 1.6) * sr)
        }
        let k = 1 - exp(-Double(frames) / (0.6 * sr))
        driftCents += (driftTarget - driftCents) * k
        driftRatio = pow(2.0, (driftCenter + driftCents) / 1200.0)
    }

    // Last values actually pushed into the AudioKit nodes. Setting an AudioKit @Parameter calls
    // AudioUnitSetParameter (not real-time-safe) — so we only write when a value truly changes.
    // -1 sentinels force a single write on the first render block of each note.
    public var lastSetFreq: Double = -1
    public var lastSetCutoff: Double = -1
    public var lastSetRes: Double = -1

    // ---- inline Moog ladder (Soundpipe sp_moogladder port) ----
    // Replaces the per-voice AudioKit MoogLadder AU. That AU's cutoff/resonance were driven by
    // `filter.cutoffFrequency = …` @Parameter writes ON THE AUDIO THREAD every block during the
    // envelope sweep — each is an AudioUnitSetParameter (KVO/observer, not RT-safe) that can stall
    // the render thread. A strum lights up several fresh voices all sweeping at once → a burst of
    // these writes stalls the thread → CoreAudio drops the cycle (overload) REGARDLESS of buffer
    // size (which is why enlarging the IO buffer changed nothing). Running the ladder inline with
    // plain floats removes the AU parameter writes, the nested AU renderBlock, and the PCM buffer
    // round-trip entirely — the ONLY change vs the original filter. The DSP is the faithful
    // sp_moogladder (real tanh, per-stage saturation), validated offline as identical frequency/
    // resonance response, stable at res=1. 6 delay + 3 tanh states, reset to 0 per note by
    // `SubState()` in assign(); zero heap alloc (all scalar fields).
    public var ld0: Float = 0, ld1: Float = 0, ld2: Float = 0, ld3: Float = 0, ld4: Float = 0, ld5: Float = 0
    public var lts0: Float = 0, lts1: Float = 0, lts2: Float = 0     // per-stage tanh state (faithful sp_moogladder)
    public var lTune: Float = 0, lRes4: Float = 0        // ramped current coeffs (stepped per sample in ladderTick)
    public var lTuneStep: Float = 0, lRes4Step: Float = 0
    public var lOldFc: Double = -1, lOldRes: Double = -1

    /// Recompute target ladder coeffs from the (swept) cutoff and set up a per-sample ramp toward them
    /// across the block — mirrors the AudioKit MoogLadder's ParameterRamper so fast resonant sweeps
    /// don't zipper. Snaps instantly on the first block of a note (lOldFc < 0).
    @inline(__always) public mutating func ladderCoeffs(cutoff: Double, res: Double, sr: Double, frames: Int) {
        if cutoff == lOldFc && res == lOldRes { lTuneStep = 0; lRes4Step = 0; return }
        let first = lOldFc < 0
        lOldFc = cutoff; lOldRes = res
        let fc = Float(cutoff / sr), f = 0.5 * Float(cutoff / sr)
        let fc2 = fc * fc, fc3 = fc2 * fc
        let fcr = 1.8730 * fc3 + 0.4955 * fc2 - 0.6490 * fc + 0.9988
        let acr = -3.9364 * fc2 + 1.8409 * fc + 0.9968
        let tuneT = (1.0 - expf(-(2.0 * Float.pi * f * fcr))) / 0.000025
        let res4T = 4.0 * Float(max(0.0, min(1.0, res))) * acr
        if first || frames < 2 {
            lTune = tuneT; lRes4 = res4T; lTuneStep = 0; lRes4Step = 0
        } else {
            let inv = 1.0 / Float(frames)
            lTuneStep = (tuneT - lTune) * inv
            lRes4Step = (res4T - lRes4) * inv
        }
    }

    @inline(__always) public mutating func ladderTick(_ x: Float) -> Float {
        let TH: Float = 0.000025
        lTune += lTuneStep; lRes4 += lRes4Step        // per-sample coeff ramp (matches AU smoothing)
        // FAITHFUL Soundpipe sp_moogladder: 2× oversampled, 4 stages each saturated with real tanh
        // (per-stage saturation is what the original AudioKit MoogLadder AU did). This is the exact
        // filter you had before troubleshooting — only difference vs the AU is that it runs inline
        // (no AudioUnitSetParameter stall). Validated offline as identical response, stable at res=1.
        for _ in 0..<2 {
            let inp = x - lRes4 * ld5
            // True tanh, deliberately — this is the voiced, on-device-approved response. (Soundpipe's
            // piecewise my_tanh was tried in Sep 2026 and reverted: it steps by ~8% at |x| = 0.5,
            // which changed how saved patches sound — CLAUDE.md invariant 7.)
            let stg0 = ld0 + lTune * (tanh(inp * TH) - lts0); ld0 = stg0; lts0 = tanh(stg0 * TH)
            let stg1 = ld1 + lTune * (lts0 - lts1);           ld1 = stg1; lts1 = tanh(stg1 * TH)
            let stg2 = ld2 + lTune * (lts1 - lts2);           ld2 = stg2; lts2 = tanh(stg2 * TH)
            let stg3 = ld3 + lTune * (lts2 - tanh(ld3 * TH)); ld3 = stg3
            ld5 = (stg3 + ld4) * 0.5; ld4 = stg3
        }
        // denormal flush once the filter has rung down to silence (keeps a stray denormal in the
        // feedback path from spiking CPU on the next note's quiet lead-in)
        if ld5 > -1e-18 && ld5 < 1e-18 { ld0 = 0; ld1 = 0; ld2 = 0; ld3 = 0; ld4 = 0; ld5 = 0; lts0 = 0; lts1 = 0; lts2 = 0 }
        return ld5
    }

    /// Recompute per block. `fc` = cutoff Hz (envelope-swept by the caller). `res` 0…1
    /// The sweep travels `fenvEff` octaves away from the knob cutoff over the env decay,
    /// then holds. Negative = classic pluck (bright → closed); positive = swell (opens up);
    /// 0 = static filter. Defaults reproduce the pre-FILT-page sweep exactly.
    public func getCoeffs(elapsed: Double) -> (fc: Double, resonance: Double) {
        let base = min(16000.0, 180.0 + liveCutoff * 10000.0)
        if fenvEff == 0 { return (base, min(1.0, liveRes)) }
        let dec = p.fenvDecay < 0 ? p.decay : p.fenvDecay
        let prog = dec > 0 ? min(1.0, elapsed / dec) : 1.0
        let fc = min(16000.0, max(120.0, base * pow(2.0, fenvEff * prog)))
        return (fc, min(1.0, liveRes))
    }

    /// Envelope value while the note is held (gated): attack ramp → decay to sustain → hold sustain.
    public func heldEnv(_ tt: Double) -> Double {
        if tt < p.attack { return p.attack > 0 ? tt / p.attack : 1 }
        if tt < p.attack + p.decay {
            let x = (tt - p.attack) / max(p.decay, 1e-9)
            return p.sustain + (1 - p.sustain) * exp(-4 * x)
        }
        return p.sustain
    }

    /// VCA Envelope value
    public func getEnv(elapsed t: Double, gated: Bool, releaseAt: Double) -> Double {
        if gated {
            if releaseAt < 0 {
                return heldEnv(t)
            } else {
                // Still climbing toward the min-hold release point: keep the held curve.
                // A negative x fed to exp(-5x) below explodes the gain instead of decaying
                // (same defect the FM ampEnv already guards against) — rapid taps / strums
                // were blasting the master compressor into seconds of silence.
                if t < releaseAt { return heldEnv(t) }
                let x = p.release > 0 ? (t - releaseAt) / p.release : 1
                if x >= 1 { return 0 }
                return heldEnv(releaseAt) * exp(-5 * x)
            }
        } else {
            if t >= total { return 0 }
            if t < p.attack { return p.attack > 0 ? t / p.attack : 1 }
            else if t < p.attack + p.decay {
                let x = p.decay > 0 ? (t - p.attack) / p.decay : 1
                return p.sustain + (1 - p.sustain) * exp(-4 * x)
            } else {
                let x = p.release > 0 ? (t - p.attack - p.decay) / p.release : 1
                return p.sustain * exp(-5 * x)
            }
        }
    }

    public mutating func renderCustomOscSample(curSR sr: Double) -> Double {
        var side = 0.0
        return renderCustomOscSample(curSR: sr, side: &side)
    }

    /// `side` receives the unison stereo-side component (s1−s2); 0 when unison is off.
    public mutating func renderCustomOscSample(curSR sr: Double, side: inout Double) -> Double {
        let ph = phase
        let fq = freq * driftRatio          // drift wobbles the oscillators, never the sampler
        let dt = fq / sr
        var o = 0.0
        if sampleActive, let buf = p.sampleBuffer {
            let ip = Int(samplePlayhead)
            if ip >= p.sampleTrimEnd || ip + 1 >= buf.count {
                sampleActive = false
                return 0
            }
            let frac = Float(samplePlayhead - Double(ip))
            o = Double(buf[ip] * (1.0 - frac) + buf[ip + 1] * frac)
            
            // Calculate varispeed playback rate
            let rootFreq = 440.0 * pow(2.0, Double(p.sampleRootMidi - 69) / 12.0)
            let rate = (freq / rootFreq) * (p.sampleRate / sr)
            samplePlayhead += rate
        } else if p.oscType == 1, let wt = p.wt {
            // MOTION: the scan position travels away from its base and back (triangle starting
            // at 0) — plucks get the classic bright→soft sweep, held notes keep evolving.
            var scan = p.scan
            if p.wtMotion != 0 {
                let x = wtTime * p.wtMotionHz
                let tri = 1.0 - abs(1.0 - 2.0 * (x - floor(x)))
                scan = min(1.0, max(0.0, scan + p.wtMotion * tri))
            }
            if uGain > 0 {
                // UNISON: centre + two detuned, scan-offset side voices, loudness-compensated
                let f1 = fq * uRatio, f2 = fq / uRatio
                let c  = wt.sample(phase: ph,   scan: scan, freq: fq)
                let s1 = wt.sample(phase: uPh1, scan: min(1.0, scan + uScanOff), freq: f1)
                let s2 = wt.sample(phase: uPh2, scan: max(0.0, scan - uScanOff), freq: f2)
                o = (c + (s1 + s2) * uGain) * uNorm
                side = (s1 - s2) * uGain * uNorm
                uPh1 += f1 / sr; uPh1 -= floor(uPh1)
                uPh2 += f2 / sr; uPh2 -= floor(uPh2)
            } else {
                o = wt.sample(phase: ph, scan: scan, freq: fq)
            }
            wtTime += 1.0 / sr
        } else if p.oscType == 0 {
            // Subtractive shapes come from the additive mip tables (analogTables) — the
            // AudioKit DynamicOscillator path used naive ramp/step tables that aliased.
            let idx = (p.type >= 0 && p.type <= 2) ? p.type : 3   // 0=saw 1=square 2=triangle else sine
            o = analogTables[idx].sample(phase: ph, scan: 0, freq: fq)
        }
        var np = ph + dt; np -= floor(np); phase = np
        return o
    }
}

public final class Voice {
    public init() {}
    public var active = false
    public var elapsed = 0.0
    public var level = 1.0
    public var track = 0
    public var slotIndex = -1
    public var gateId = 0           // matches a noteOff; 0 = one-shot
    public var gated = false        // held note — sustains until released
    public var releaseAt = -1.0     // elapsed time the gate lifted; <0 while still held
    public var pan: Float = 0       // SPREAD offset (side-bus share), 0 = centre
    public var card = VoiceCard()   // analog voice: this slot's component tolerances + thermal state
    public var subA = SubState()
    public var subB = SubState()
}


public struct ThState {
    public init() {}
    public var active = false
    public var targetGain = 0.0
    public var freq = 440.0
    public var track = 0
    public var p1 = SubOscParams()
    public var p2 = SubOscParams()
}

public struct ActiveSamplerNote {
    public init(track: Int, note: Int, gateId: Int) { self.track = track; self.note = note; self.gateId = gateId }
    public var track: Int
    public var note: Int
    public var gateId: Int
}

// Generalised one-shot hit — drives both synthesised drums and sampler playback (v3).
// startFrame/endFrame are non-destructive trim offsets; rate is the varispeed factor (1 = native).
public struct DrumHit {
    public init(buffer: [Float], level: Float, track: Int, startFrame: Int = 0, endFrame: Int = -1,
                rate: Double = 1.0, pan: Float = 0) {
        self.buffer = buffer; self.level = level; self.track = track
        self.startFrame = startFrame; self.endFrame = endFrame; self.rate = rate; self.pan = pan
    }
    public var buffer: [Float]; var level: Float; var track: Int
    public var startFrame: Int = 0
    public var endFrame: Int = -1          // -1 => play to end of buffer
    public var rate: Double = 1.0          // playback-rate ratio (B1 varispeed)
    public var pan: Float = 0              // SPREAD offset, 0 = centre
}
public final class DrumPlayer {
    public init() {}
    public var active = false
    public var buf: [Float] = []
    public var posF: Double = 0            // fractional read position (for varispeed interpolation)
    public var endFrame = 0
    public var rate: Double = 1.0
    public var level: Float = 1
    public var track = 0
    public var pan: Float = 0
}
