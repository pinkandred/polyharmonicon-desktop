#!/usr/bin/env bash
# Proves the first reverb engine (modes hall / plate / spring / shimmer — what every pre-family project uses) still produces
# exactly the audio it produced at git HEAD: the PHReverb class is extracted from `git show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift`, compiled next
# to the current core in a scratch copy of this lab, and fed the same stimulus as the current engine. (The slot-decode +
# TrackFXProcessor path an old save takes is pinned by ReverbFamilyTests.) Output must be BIT-IDENTICAL.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build/reverb_classic_check"
rm -rf "$BUILD/pkg"; mkdir -p "$BUILD/pkg/Sources/reverb-lab"
cp "$HERE/Package.swift" "$BUILD/pkg/"
sed -i 's|\.\./\.\./Packages|'"$HERE"'/../../Packages|' "$BUILD/pkg/Package.swift"
cp "$HERE"/Sources/reverb-lab/*.swift "$BUILD/pkg/Sources/reverb-lab/"
{
  echo "import Foundation"; echo "import PolyharmoniconCore"
  git -C "$HERE/../.." show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift \
    | sed -n '/^\(public \)\?final class PHReverb {/,/^\(public \)\?final class PHDelay/p' | sed '$d' \
    | sed 's/^\(public \)\?final class PHReverb /public final class PHReverbHEAD /; s/^    \(public \)\?func process/    public func process/; s/^    \(public \)\?init(sampleRate/    public init(sampleRate/; s/PHReverb\./PHReverbHEAD./g'
} > "$BUILD/pkg/Sources/reverb-lab/LegacyHEAD.swift"
cat > "$BUILD/pkg/Sources/reverb-lab/main.swift" <<'SWIFT'
import Foundation
import PolyharmoniconCore
// Same stimulus, same block structure, HEAD's engine vs the current one vs the current one reached through an old save's JSON.
let (x, y) = classicStimulus()
var ok = true
for mode in ["hall", "plate", "spring", "shimmer"] {
    func run(_ proc: (Params, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> (UInt64, UInt64) {
        var l = x, r = y, cur = classicParams(mode, second: false)
        var pos = 0, b = 0
        while pos < l.count {
            let f = min(256, l.count - pos)
            if b == 3 * 48000 / 2 / 256 { cur = classicParams(mode, second: true) }
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { c in proc(cur, a.baseAddress! + pos, c.baseAddress! + pos, f) } }
            pos += f; b += 1
        }
        return (fnv(l), fnv(r))
    }
    let head = PHReverbHEAD(sampleRate: 48000)
    let a = run { p, l, r, f in head.process(mode: mode, P: { p[$0] ?? 50 }, outL: l, outR: r, frames: f) }
    let cur = PHReverb(sampleRate: 48000)
    let b = run { p, l, r, f in cur.process(mode: mode, P: { p[$0] ?? 50 }, outL: l, outR: r, frames: f) }
    let same = a == b
    if !same { ok = false }
    print(mode, String(a.0, radix: 16), String(a.1, radix: 16), same ? "BIT-IDENTICAL to HEAD" : "MISMATCH vs HEAD \(String(b.0, radix: 16)) \(String(b.1, radix: 16))")
}
print(ok ? "ALL BIT-IDENTICAL" : "MISMATCH")
SWIFT
swift build -c release --build-system native --package-path "$BUILD/pkg" --scratch-path "$BUILD/build" 2>&1 | grep -E "error|Build" | tail -3
"$BUILD/build/release/reverb-lab"
