#!/usr/bin/env bash
# Proves the v1 distortion + bit-crusher processors are untouched since git HEAD. The code that makes their audio is cut out of
# `git show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift` and out of the working tree and compared byte for byte:
#   1. softSat (the shared soft clipper)               2. final class PHShaper (soft / tapesat / waveshaper / fuzz, 2x half-band, 39-sample dry delay)
#   3. bitCrusherMono + bitCrusherStereo               4. FXParam raw values: HEAD's cases must be an unchanged PREFIX of today's (append-only)
# PHShaper.rearm() (added by the TRUE-WET pass: a re-activated slot starts at its controls, not fading from a stale value) is the one addition and is excluded: it is
# never on the audio path of a running slot.
# (DistortionFamilyTests.testLegacyProcessorsAreUntouchedAndDeterministic runs the old modes through the real TrackFXProcessor.)
set -euo pipefail
cd "$(dirname "$0")/../.."
NOW=Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
git show HEAD:Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/FXChain.swift > "$T/head.swift"
ok=1
nopub() { sed -E 's/\bpublic //g'; }   # the Linux port made some declarations public; access level is not audio
cut_softsat() { sed -n '/^\(public \)\?func softSat(/,/^}/p' "$1" | nopub; }
cut_shaper()  { sed -n '/^\(public \)\?final class PHShaper {/,/^\(public \)\?final class PHDynamics/p' "$1" | sed '$d' | nopub | grep -v -e 'rearm' -e 'A (re)activated slot starts its controls'; }
cut_crush()   { { sed -n '/private func bitCrusherMono(/,/^    }$/p;/private func bitCrusherStereo(/,/^    }$/p' "$1"; } | nopub; }
cut_params()  { sed -n '/^\(public \)\?enum FXParam: Int, CaseIterable {/,/^}/p' "$1" | sed 's|//.*||' | tr ',' '\n' | sed -E 's/^[[:space:]]*(case[[:space:]]+)?//; s/[[:space:]]+$//; /^(.*enum FXParam.*|.*CaseIterable.*|\})?$/d' ; }
for part in softsat shaper crush; do
  "cut_$part" "$T/head.swift" > "$T/h_$part"; "cut_$part" "$NOW" > "$T/n_$part"
  lines=$(wc -l < "$T/h_$part")
  if [ "$lines" -lt 3 ]; then echo "$part: extraction failed ($lines lines)"; ok=0
  elif cmp -s "$T/h_$part" "$T/n_$part"; then echo "$part  $(sha256sum < "$T/h_$part" | cut -c1-16)  $lines lines  BYTE-IDENTICAL to HEAD"
  else echo "$part  DIFFERS from HEAD"; diff "$T/h_$part" "$T/n_$part" | head -10; ok=0; fi
done
cut_params "$T/head.swift" > "$T/h_p"; cut_params "$NOW" > "$T/n_p"
hn=$(wc -l < "$T/h_p")
if [ "$hn" -gt 10 ] && head -n "$hn" "$T/n_p" | cmp -s - "$T/h_p"; then echo "FXParam  $hn HEAD cases are an unchanged prefix of today's $(wc -l < "$T/n_p")  OK"; else echo "FXParam  raw values CHANGED"; ok=0; fi
[ $ok = 1 ] && echo "LEGACY: ALL IDENTICAL" || { echo "LEGACY: MISMATCH"; exit 1; }
