import Foundation
import PolyharmoniconCore

@inline(__always) func nowNs() -> UInt64 { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec) }

struct BenchResult { var avg: Double, p99: Double, worst: Double }

func worstParams(_ mode: String) -> Params {
    var p = defaultParams(mode)
    switch mode {
    case "tape2": p[.heads] = 100; p[.fback] = 85; p[.drive] = 100; p[.age] = 100; p[.wow] = 100
    case "multitap2": p[.taps] = 100; p[.fback] = 60; p[.damp] = 80
    case "slap2": p[.fback] = 100; p[.punch] = 100
    case "reverse2": p[.fback] = 60; p[.blend] = 100; p[.width] = 100
    case "pitch2": p[.fback] = 90; p[.chain] = 100; p[.width] = 100; p[.pitch] = 100
    case "gran2": p[.dens] = 100; p[.grain] = 70; p[.scatter] = 100; p[.fback] = 100; p[.dir] = 50; p[.pitch] = 100
    default: for k in FXParam.allCases where p[k] != nil && k != .mix { p[k] = 100 }
    }
    p[.mix] = 100
    return p
}

/// Render-thread cost of one delay instance, 256-frame blocks at 48 kHz: avg / p99 / worst per block in µs.
func benchEngine(_ mode: String, _ params: Params, blocks: Int = 5000, sr: Double = 48000, synced: Bool = false) -> BenchResult {
    let n = 256
    let noise = whiteNoise(n * 64, seed: 2, amp: 0.1)
    var l = [Float](repeating: 0, count: n), r = l
    let p = params
    func P(_ k: FXParam) -> Double { p[k] ?? 50 }
    let legacy = PHDelay(sampleRate: sr), fam = PHDelayFamily(sampleRate: sr)
    if isFamily(mode) { fam.prepare(mode: mode) }
    var times = [Double](); times.reserveCapacity(blocks)
    var m = DLMusic(); m.running = true; m.samplesPer16th = 6000
    for b in 0..<(blocks + 400) {
        for i in 0..<n { l[i] = noise[((b % 64) * n + i)]; r[i] = noise[(((b + 7) % 64) * n + i)] }
        m.sampleTime = Int64(b * n)
        let t0 = nowNs()
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
            if isFamily(mode) { fam.process(mode: mode, P: P, synced: synced, bpm: 120, music: m, outL: a.baseAddress!, outR: c.baseAddress!, frames: n) }
            else { legacy.process(mode: mode, timeSec: 0.25, feedback: P(.fback) / 100, aux: 0.5, mix: 1, outL: a.baseAddress!, outR: c.baseAddress!, frames: n) } } }
        let dt = Double(nowNs() - t0) / 1000
        if b >= 400 { times.append(dt) }
    }
    times.sort()
    return BenchResult(avg: times.reduce(0, +) / Double(times.count), p99: times[Int(Double(times.count) * 0.99)], worst: times.last!)
}

func runBench(_ rep: Report) {
    rep.line("== CPU: one delay instance, 256-frame blocks at 48 kHz (budget 5333 µs/block). avg / p99 / worst µs and % of budget ==")
    rep.line("(single thread, this machine; the real-instrument workloads are in tests/delay_bench.c)")
    var rows: [[Double]] = []
    for (i, mode) in (familyModes + legacyModes).enumerated() {
        let d = benchEngine(mode, defaultParams(mode)), w = benchEngine(mode, worstParams(mode))
        let pct = { (x: Double) in x / 5333 * 100 }
        rep.line(String(format: "%@  default: avg %6.1f  p99 %6.1f  worst %6.1f µs  (%.2f%% / %.2f%% / %.2f%%)   worst settings: avg %6.1f  p99 %6.1f  worst %6.1f µs  (%.2f%% / %.2f%% / %.2f%%)",
                        niceName(mode).padding(toLength: 13, withPad: " ", startingAt: 0) as NSString, d.avg, d.p99, d.worst, pct(d.avg), pct(d.p99), pct(d.worst), w.avg, w.p99, w.worst, pct(w.avg), pct(w.p99), pct(w.worst)))
        rows.append([Double(i), d.avg, d.p99, d.worst, w.avg, w.p99, w.worst])
    }
    // synced worst (grid math every block)
    for mode in ["multitap2", "reverse2", "gran2"] {
        let w = benchEngine(mode, worstParams(mode), synced: true)
        rep.line(String(format: "%@  worst settings, SYNCED: avg %6.1f  p99 %6.1f  worst %6.1f µs", niceName(mode).padding(toLength: 13, withPad: " ", startingAt: 0) as NSString, w.avg, w.p99, w.worst))
    }
    rep.csv("bench.csv", ["engine", "avg", "p99", "worst", "avgW", "p99W", "worstW"], rows)
}

/// Heap allocations during process(): run under LD_PRELOAD=build/libmalloc_count.so (see run_lab.sh). Counts malloc/calloc/realloc calls.
func runNoAlloc(_ rep: Report) {
    guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "ph_malloc_count") else { rep.line("noalloc: run with LD_PRELOAD=libmalloc_count.so"); return }
    let counter = sym.assumingMemoryBound(to: UInt.self)
    rep.line("== Heap allocations inside process() (per-block rate from 200- vs 1000-block runs, parameters changing every block, synced and free, scale mode) ==")
    for mode in familyModes + legacyModes {
        for synced in [false, true] {
            if !isFamily(mode) && synced { continue }
            let fam = PHDelayFamily(sampleRate: 48000), legacy = PHDelay(sampleRate: 48000)
            if isFamily(mode) { fam.prepare(mode: mode) }
            var l = [Float](repeating: 0.1, count: 256), r = l
            var p = defaultParams(mode)
            if mode == "gran2" { p[.pitch] = 100 * 10 / 13 }                           // SCALE (random diatonic): the scale code runs per grain
            let keys = Array(p.keys)
            var m = DLMusic(); m.running = true; m.samplesPer16th = 6000; m.refNote = 57
            var blockNo = 0
            func block(_ b: Int) {
                for k in keys where k != .mix { p[k] = Double((b * 7 + k.rawValue * 13) % 101) }
                let pp = p
                m.sampleTime = Int64(b * 256); blockNo = b
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                    if isFamily(mode) { fam.process(mode: mode, P: { pp[$0] ?? 50 }, synced: synced, bpm: 120, music: m, outL: a.baseAddress!, outR: c.baseAddress!, frames: 256) }
                    else { legacy.process(mode: mode, timeSec: 0.25, feedback: 0.4, aux: 0.5, mix: 0.5, outL: a.baseAddress!, outR: c.baseAddress!, frames: 256) } } }
            }
            for b in 0..<50 { block(b) }
            let c0 = counter.pointee
            for b in 0..<200 { block(b) }
            let c1 = counter.pointee
            for b in 0..<1000 { block(b) }
            let c2 = counter.pointee
            _ = blockNo
            rep.line("\(niceName(mode).padding(toLength: 13, withPad: " ", startingAt: 0)) \(synced ? "synced" : "free  ") \(String(format: "%.3f", Double((c2 - c1) - (c1 - c0)) / 800)) heap allocations per block (incl. the lab's own parameter dictionary)")
        }
    }
}
