import Foundation
import PolyharmoniconCore

/// Production ladder (AnalogVoice.ladder at 96 kHz): magnitude response measured with sines at several input
/// levels — how resonance and passband change with signal level (the large-signal "describing function").
func runFilterLevel(_ out: String) {
    let rep = Report(out)
    let rate = 96000.0
    rep.line("Production ladder, fc = 1 kHz: gain (dB) vs frequency at input levels 0.05 / 1 / 3 (2·Vt units)")
    var rows: [[Double]] = []
    for k in [0.0, 2.0, 3.5] {
        rep.line(String(format: "  k = %.1f", k))
        var f = 50.0
        while f <= 12000 {
            var line = String(format: "    %6.0f Hz:", f)
            var row = [k, f]
            for lvl in [0.05, 1.0, 3.0] {
                let n = Int(rate * 0.3) + Int(rate / f * 8)
                let x = (0..<n).map { lvl * sin(2 * Double.pi * f * Double($0) / rate) }
                let y = AnalogVoice.labLadder(x, fc: 1000, k: k, rate: rate).map { Float($0) }
                let g = db(amplitude(y, f, from: n / 2, to: n, rate: rate) / lvl)
                line += String(format: "  %6.1f", g); row.append(g)
            }
            rep.line(line); rows.append(row)
            f *= pow(2, 1.0 / 3)
        }
    }
    rep.csv("filter_level.csv", ["k", "hz", "db_in0.05", "db_in1", "db_in3"], rows)
    // analog saw harmonic series (for the plot next to the Voyager measurement)
    let xa = analogOscillator(type: 0, freq: 110, frames: 96000)
    let h = harmonics(xa, f0: 110, count: 40, from: 30000, to: 96000)
    rep.csv("osc_analog_saw110_harmonics.csv", ["k", "db_re_ideal"], (1...40).map { [Double($0), db(h[$0 - 1] / h[0]) - db(1 / Double($0))] })
    rep.save("filter_level.txt")
}
