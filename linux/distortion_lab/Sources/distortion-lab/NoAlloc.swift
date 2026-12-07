import Foundation
import PolyharmoniconCore

/// Heap allocations inside process(): run under LD_PRELOAD=build/libmalloc_count.so (see run_lab.sh). The per-block rate is the difference between a
/// 200-block and a 1000-block run (setup and the lab's own parameter dictionary cancel out), with every control changing every block.
func runNoAlloc(_ rep: Report) {
    guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "ph_malloc_count") else { rep.line("noalloc: run with LD_PRELOAD=libmalloc_count.so"); return }
    let counter = sym.assumingMemoryBound(to: UInt.self)
    rep.line("== Heap allocations inside process() (per-block rate from 200- vs 1000-block runs; every control changes every block) ==")
    let modes = ["tapesat2", "dist2", "fuzz2", "crush2"]
    var worst = 0.0
    for scenario in ["mono", "stereo", "mono, mode switched every block", "stereo, hostile input (huge, NaN, Inf, denormal)"] {
        for mode in (scenario.contains("switched") ? ["all four"] : modes) {
            let fam = PHDistortionFamily(sampleRate: 48000)
            for m in modes { fam.prepare(mode: m) }
            var l = [Float](repeating: 0.1, count: 256), r = l
            var p: [FXParam: Double] = [:]
            for k in FXParam.allCases { p[k] = 50 }
            let keys = Array(p.keys)
            func block(_ b: Int, call: Bool = true) {
                for k in keys where k != .mix { p[k] = Double((b * 7 + k.rawValue * 13) % 101) }
                p[.mix] = Double((b * 29) % 101)
                let pp = p, md = mode == "all four" ? modes[b % 4] : mode
                if scenario.contains("hostile") {
                    for i in 0..<256 { let v = (b + i) % 97; l[i] = v == 0 ? .nan : (v == 1 ? .infinity : (v == 2 ? 1e30 : (v == 3 ? 1e-40 : 0.3 * sinf(Float(i + b * 256) * 0.05)))); r[i] = l[i] }
                }
                if !call { return }
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in
                    fam.process(mode: md, P: { pp[$0] ?? 50 }, l: a.baseAddress!, r: scenario.hasPrefix("stereo") ? c.baseAddress! : nil, frames: 256) } }
            }
            for b in 0..<50 { block(b) }
            let c0 = counter.pointee
            for b in 0..<200 { block(b) }
            let c1 = counter.pointee
            for b in 0..<1000 { block(b) }
            let c2 = counter.pointee
            // the same loop WITHOUT the process() call: what the lab itself allocates (the parameter dictionary copy)
            let b0 = counter.pointee
            for b in 0..<200 { block(b, call: false) }
            let b1 = counter.pointee
            for b in 0..<1000 { block(b, call: false) }
            let b2 = counter.pointee
            let base = Double(Int(b2 - b1) - Int(b1 - b0)) / 800
            let per = Double(Int(c2 - c1) - Int(c1 - c0)) / 800 - base
            worst = max(worst, per)
            rep.line("\(mode.padding(toLength: 9, withPad: " ", startingAt: 0)) \(scenario.padding(toLength: 52, withPad: " ", startingAt: 0)) \(String(format: "%.3f", per)) heap allocations per block (lab overhead \(String(format: "%.1f", base)) subtracted)")
        }
    }
    rep.line(worst < 0.01 ? "NOALLOC: ALL OK (no heap allocation inside process())" : "NOALLOC: FAILED (worst \(worst) per block)")
}
