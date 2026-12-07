#!/usr/bin/env bash
# Proves the first delay engine (modes pingpong / slapback / multitap — what every pre-family project uses) still produces
# exactly the audio it produced at git HEAD: the PHDelay class is extracted from `git show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift`, compiled next
# to the current core in a scratch copy of this lab, and fed the same stimulus as the current engine. (The slot-decode +
# TrackFXProcessor path an old save takes is pinned by DelayFamilyTests.) Output must be BIT-IDENTICAL.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"; BUILD="$HERE/../build/delay_classic_check"
rm -rf "$BUILD/pkg"; mkdir -p "$BUILD/pkg/Sources/delay-lab"
cp "$HERE/Package.swift" "$BUILD/pkg/"
sed -i 's|\.\./\.\./Packages|'"$HERE"'/../../Packages|' "$BUILD/pkg/Package.swift"
cp "$HERE"/Sources/delay-lab/ClassicHash.swift "$BUILD/pkg/Sources/delay-lab/ClassicHashLib.swift"
{
  echo "import Foundation"; echo "import PolyharmoniconCore"
  git -C "$HERE/../.." show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift \
    | sed -n '/^\(public \)\?final class PHDelay {/,/^private struct Halfband/p' | sed '$d' \
    | sed 's/^\(public \)\?final class PHDelay /public final class PHDelayHEAD /; s/^    \(public \)\?func process/    public func process/; s/^    \(public \)\?init(sampleRate/    public init(sampleRate/'
} > "$BUILD/pkg/Sources/delay-lab/LegacyHEAD.swift"
cat > "$BUILD/pkg/Sources/delay-lab/main.swift" <<'SWIFT'
import Foundation
import PolyharmoniconCore
// Same stimulus, same block structure, HEAD's engine vs the current one.
var ok = true
for mode in ["pingpong", "slapback", "multitap"] {
    let head = PHDelayHEAD(sampleRate: 48000)
    let a = classicDelayRun(mode) { m, t, fb, aux, mix, l, r, f in head.process(mode: m, timeSec: t, feedback: fb, aux: aux, mix: mix, outL: l, outR: r, frames: f) }
    let cur = PHDelay(sampleRate: 48000)
    let b = classicDelayRun(mode) { m, t, fb, aux, mix, l, r, f in cur.process(mode: m, timeSec: t, feedback: fb, aux: aux, mix: mix, outL: l, outR: r, frames: f) }
    let same = a == b
    if !same { ok = false }
    print(mode, String(a.0, radix: 16), String(a.1, radix: 16), same ? "BIT-IDENTICAL to HEAD" : "MISMATCH vs HEAD \(String(b.0, radix: 16)) \(String(b.1, radix: 16))")
}
print(ok ? "ALL BIT-IDENTICAL" : "MISMATCH")
SWIFT
swift build -c release --build-system native --package-path "$BUILD/pkg" --scratch-path "$BUILD/build" 2>&1 | grep -E "error|Build" | tail -3
"$BUILD/build/release/delay-lab"
