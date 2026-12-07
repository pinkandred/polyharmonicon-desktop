import Foundation
import PolyharmoniconCore

/// Self-oscillation pitch and level of the production ladder vs feedback k (zero input, impulse start).
func productionSelfOsc(fc: Double, k: Double, rate: Double = 96000) -> (cents: Double, amp: Double) {
    let n = Int(rate * 1.2)
    var x = [Double](repeating: 0, count: n); x[0] = 0.02
    let y = AnalogVoice.labLadder(x, fc: fc, k: k, rate: rate).map { Float($0) }
    let a = Int(rate * 0.7)
    let f = measureF0(y, from: a, to: n, rate: rate)
    var pk = 0.0
    for i in a..<n { pk = max(pk, Double(abs(y[i]))) }
    return (f > 0 ? 1200 * log2(f / fc) : .nan, pk)
}

func runSelfOscFit(_ out: String) {
    let rep = Report(out)
    rep.line("Self-oscillation of the production ladder (96 kHz internal): pitch error (cents re cutoff) and amplitude")
    var rows: [[Double]] = []
    var fitK: [Double] = [], fitC: [Double] = []
    for k in stride(from: 4.05, through: 5.4, by: 0.15) {
        var line = String(format: "  k %.2f:", k)
        var acc = 0.0, cnt = 0.0
        for fc in [110.0, 440, 1760, 3520] {
            let r = productionSelfOsc(fc: fc, k: k)
            line += String(format: "  %5.0f Hz %+6.1f¢ (%.3f)", fc, r.cents, r.amp)
            rows.append([k, fc, r.cents, r.amp])
            if fc <= 1760 && r.cents.isFinite { acc += r.cents; cnt += 1 }
        }
        rep.line(line)
        if cnt > 0 { fitK.append(k - 4); fitC.append(-acc / cnt) }
    }
    // least-squares c(x) = a·x + b·x²  (x = k − 4), the trim to ADD so the oscillation lands on the cutoff
    var s11 = 0.0, s12 = 0.0, s22 = 0.0, t1 = 0.0, t2 = 0.0
    for i in 0..<fitK.count {
        let x = fitK[i], x2 = x * x
        s11 += x * x; s12 += x * x2; s22 += x2 * x2; t1 += x * fitC[i]; t2 += x2 * fitC[i]
    }
    let det = s11 * s22 - s12 * s12
    let a = (t1 * s22 - t2 * s12) / det, b = (s11 * t2 - s12 * t1) / det
    rep.line(String(format: "  fit: trim(k) = %.2f·(k−4) %+.2f·(k−4)²  cents", a, b))
    for i in 0..<fitK.count { rep.line(String(format: "     k−4 %.2f: needed %+6.1f  fit %+6.1f", fitK[i], fitC[i], a * fitK[i] + b * fitK[i] * fitK[i])) }
    rep.csv("selfosc_production.csv", ["k", "fc", "cents", "amp"], rows)
    rep.save("selfosc.txt")
}
