import Foundation
import PolyharmoniconCore

@inline(__always) func nowNs() -> UInt64 { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec) }

struct BenchResult { var avg: Double, p99: Double, worst: Double }

/// Render-thread cost of one reverb instance, 256-frame blocks at 48 kHz: avg / p99 / worst per block in µs.
func benchEngine(_ e: Eng, _ params: Params, blocks: Int = 6000, sr: Double = 48000) -> BenchResult {
    let n = 256
    let noise = pinkNoise(n * 64, seed: 2, rms: 0.1)
    var l = [Float](repeating: 0, count: n), r = l
    var p = params
    func P(_ k: FXParam) -> Double { p[k] ?? 50 }
    let legacy = PHReverb(sampleRate: sr), fam = PHReverbFamily(sampleRate: sr)
    fam.prepare(mode: e.mode)
    var times = [Double](); times.reserveCapacity(blocks)
    for b in 0..<(blocks + 400) {
        for i in 0..<n { l[i] = noise[((b % 64) * n + i)]; r[i] = noise[(((b + 7) % 64) * n + i)] }
        let t0 = nowNs()
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
            switch e {
            case .legacy(let m): legacy.process(mode: m, P: P, outL: a.baseAddress!, outR: c.baseAddress!, frames: n)
            case .family(let m): fam.process(mode: m, P: P, outL: a.baseAddress!, outR: c.baseAddress!, frames: n)
            } } }
        let dt = Double(nowNs() - t0) / 1000
        if b >= 400 { times.append(dt) }
    }
    times.sort()
    return BenchResult(avg: times.reduce(0, +) / Double(times.count), p99: times[Int(Double(times.count) * 0.99)], worst: times.last!)
}

func runBench(_ rep: Report) {
    rep.line("== CPU: one reverb instance, 256-frame blocks at 48 kHz (budget 5333 µs/block). avg / p99 / worst µs and % of budget ==")
    rep.line("(single thread, this machine; the real-instrument workloads are in tests/reverb_bench.c)")
    var rows: [[Double]] = []
    for (i, e) in allEngines.enumerated() {
        var worst = defaultParams(e)
        for k in FXParam.allCases where worst[k] != nil && k != .mix { worst[k] = 100 }
        worst[.mix] = 100
        if e.mode.hasPrefix("shimmer") && e.isFamily { worst[.pitch] = 100 }       // DUAL = two phase vocoders
        let d = benchEngine(e, defaultParams(e)), w = benchEngine(e, worst)
        let pct = { (x: Double) in x / 5333 * 100 }
        rep.line(String(format: "%@  default: avg %6.1f  p99 %6.1f  worst %6.1f µs  (%.2f%% / %.2f%% / %.2f%%)   worst settings: avg %6.1f  p99 %6.1f  worst %6.1f µs  (%.2f%% / %.2f%% / %.2f%%)",
                        e.name.padding(toLength: 10, withPad: " ", startingAt: 0) as NSString, d.avg, d.p99, d.worst, pct(d.avg), pct(d.p99), pct(d.worst), w.avg, w.p99, w.worst, pct(w.avg), pct(w.p99), pct(w.worst)))
        rows.append([Double(i), d.avg, d.p99, d.worst, w.avg, w.p99, w.worst])
    }
    rep.csv("bench.csv", ["engine", "avg", "p99", "worst", "avgW", "p99W", "worstW"], rows)
}

/// Heap allocations during process(): run under LD_PRELOAD=build/libmalloc_count.so (see run_lab.sh). Counts malloc/calloc/realloc calls.
func runNoAlloc(_ rep: Report) {
    guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "ph_malloc_count") else { rep.line("noalloc: run with LD_PRELOAD=libmalloc_count.so"); return }
    let counter = sym.assumingMemoryBound(to: UInt.self)
    rep.line("== Heap allocations inside process() (per-block rate from 200- vs 1000-block runs, parameters changing every block) ==")
    for e in allEngines {
        let fam = PHReverbFamily(sampleRate: 48000), legacy = PHReverb(sampleRate: 48000)
        fam.prepare(mode: e.mode)
        var l = [Float](repeating: 0.1, count: 256), r = l
        var p = defaultParams(e)
        func P(_ k: FXParam) -> Double { p[k] ?? 50 }
        let keys = Array(p.keys)
        func block(_ b: Int) {
            for k in keys where k != .mix { p[k] = Double((b * 7 + k.rawValue * 13) % 101) }
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                switch e { case .legacy(let m): legacy.process(mode: m, P: P, outL: a.baseAddress!, outR: c.baseAddress!, frames: 256)
                           case .family(let m): fam.process(mode: m, P: P, outL: a.baseAddress!, outR: c.baseAddress!, frames: 256) } } }
        }
        for b in 0..<50 { block(b) }
        let c0 = counter.pointee
        for b in 0..<200 { block(b) }
        let c1 = counter.pointee
        for b in 0..<1000 { block(b) }
        let c2 = counter.pointee
        rep.line("\(e.name.padding(toLength: 10, withPad: " ", startingAt: 0)) \(String(format: "%.3f", Double((c2 - c1) - (c1 - c0)) / 800)) heap allocations per block")
    }
}
