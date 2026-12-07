# SMPL v2 — sampler, multisample, capture, AUTO SAMPLE: research, measurements, decisions

Labels used for every claim: **DOCUMENTED** (stated by a source I read), **MEASURED** (a number from this repository's lab or tests), **DSP APPROXIMATION** (a standard
technique used knowingly as an approximation), **POLYHARMONICON DESIGN CHOICE**, **FOLKLORE** (widely repeated, I did not verify it, nothing here depends on it).
Numbers come from `linux/sampler_lab/results/` (`engine.txt`, `interpolation.txt`, `audit_first_sampler.txt`, `alias.csv`) and the test suites listed at the end.

## 1. Sources

Read in this pass (fetched and read, 2026-10-01):
- Julius O. Smith III, *Digital Audio Resampling* (CCRMA): overview, *Theory of Ideal Bandlimited Interpolation*, *Implementation*.
  - DOCUMENTED: when resampling down "the lowpass cutoff must be placed below half the new lower sampling rate"; the ideal kernel is `min{1,Fs'/Fs}·sinc(min{Fs,Fs'}t)`.
  - DOCUMENTED: practical resamplers store a windowed-sinc table with L samples per zero crossing, interpolate linearly between table entries (storing differences to speed it up), and use a Kaiser window; "approximately twice as many multiply-adds per sample for each halving of the transition band width" at a fixed stop-band spec.
  - The page does not discuss *pitch shifting* by varispeed. That a varispeed sampler is the same operation as sample-rate conversion with ratio = 2^(semitones/12) is my reasoning (DSP APPROXIMATION: exact in the band-limited sense; the formant moves with the pitch, which is what varispeed means).
- PipeWire documentation, *Node/Stream properties*:
  - DOCUMENTED: `target.object` = node.name or object.serial; `node.dont-fallback` = do not link to the default target if the named one fails; `node.dont-reconnect` = if the target is destroyed, destroy the node (and do not move it to another sink/source); `node.passive` = does not keep sinks/sources busy; `node.latency` = suggested latency fraction.
  - NOT documented on that page, verified by experiment instead (MEASURED, §6): `stream.capture.sink` (capture a sink's monitor) and what `PIPEWIRE_NODE` does to a stream that already names its target.
- This repository: `Sampler.swift`, `PortableExtras.swift` (the first sampler), `VoicePool.swift`, `Storage.swift`, `pa.c`, `AppState.swift` sample paths; `pw-record --help`, `pw-play --help`, `pw-dump` output of this machine's PipeWire 1.6.8.

NOT read in this pass (no claim below rests on them): Laroche/Dolson, Bencina, the Roland/Akai/E-mu sampler manuals, Kontakt/EXS24/SFZ documentation, the SFZ spec, YIN beyond what I remember of de Cheveigné & Kawahara (2002) (FOLKLORE-grade recall: the cumulative-mean-normalised difference function and a threshold near 0.1–0.15 — the implementation in `SampleAnalysis.detectRoot` is tested on synthetic material only, see §8), and any listening study of vintage sampler character. **No vintage sampler is emulated**; the design brief ("do not make it darker to hide aliasing, no cosplay") is met by *removing* aliasing with a filter whose cutoff is as high as the new Nyquist allows, not by adding a fixed low-pass or bit-reduction.

## 2. Audit of the first sampler (MEASURED, `audit_first_sampler.txt`)
| area | finding |
|---|---|
| pitch/root | exact (0.00 ¢ at 44.1/48/96 kHz sources). Root = MIDI note at rate 1.0. |
| interpolation | 2-point linear. 10 kHz tone off the sample grid: −1.28 dB; −3.9 dB droop at half-Nyquist per fractional phase; −4.6 dB at 20 kHz when converting 44.1→48 kHz. |
| aliasing | none removed. 6 kHz sample +24 st (→24 kHz): 0.0 dB fold-back. 12 kHz +7 st: strongest non-harmonic component −22 dB. |
| loops | none: a voice ends at the buffer's end. |
| stereo | summed to mono at import. |
| envelope | fixed 1 ms attack / 5 ms release (linear). |
| voice stealing | oldest voice cut instantly: a step up to its own amplitude (0.12 on the summed output). |
| scheduling | wall-clock `atScheduledWallTime` on the main thread (≤ one block + main-thread jitter late); not sample accurate. |
| RT safety | `SVoice` held a Swift array; replacing a voice on the render thread could free the previous voice's last reference there. |
| storage | unreferenced sample WAVs were **deleted** by `purgeUnreferencedSampleFiles` after a delete/clear. |
| capture | mono, unbounded memory growth in `SampleRecorder`, acoustic/mic only. |

## 3. Reading kernel: experiments and the decision (`interpolation.txt`, MEASURED)
Candidates on a long mono buffer, ratio r = source frames per output frame: linear (old), Hermite 4-pt, Lagrange 6-pt, windowed sinc 16 / 32 taps with cutoff following the ratio, and an octave mip pyramid + sinc.
- Linear, Hermite and Lagrange do **not** suppress beyond-Nyquist content (0 to −4.5 dB left) and droop in-band (linear −10 dB at the band edge in the worst case). They are fine for small down-transpositions and wrong for upward ones.
- Sinc with cutoff = min(1, 1/r)·0.97 of the source Nyquist and support stretched with 1/cutoff: alias −96 to −104 dB (the floor of the metric is −95.7 dB), in-band level 0.00 dB, band-edge −0.4…−1.1 dB.
- 16 taps were not enough: alias only −42.8 dB at r ≥ 2 (edge level −2.9 dB), and −0.67 dB in-band / −36 dB spurious at r < 1 (32 taps: 0.00 dB / −95.7 dB).
- Direct kernel evaluation per sample is far too slow (µs); the shipped design is table driven as Smith describes: 512 phases (narrow, 32 taps, r ≤ 1) and 256 phases (wide, 64 taps, 48 geometric cutoff classes 2^(k/16), r up to 8), linear interpolation between phases (≈ −90 dB), unity DC gain at every phase, Kaiser β = 9. **DSP APPROXIMATION**: the cutoff is quantised *downwards* to a class (never above what the ratio needs), so at most ≈ 4 % of the top of the band is given up, never aliasing.
- Octave mips (non-looped samples, built at load by 64-tap half-band decimation, cutoff 0.485 fs): a note at ratio ≥ 2 reads the level whose residual ratio is in [1,2), which keeps the cost per voice flat (§9). Loops are baked with a guard region continuing the loop, so a loop has no mips (a loop point rarely lies on a multiple of 8 frames and rounding it would change the loop's period, which is audible); ratios above 8 on a looped sample are capped (documented limit, ≈ +36 st on a loop).
- Not chosen: a fixed low-pass after a linear interpolator (it would be the "make it darker" fix); oversampling the whole instrument (cost for every voice, and still no stop-band at ratio 4).

**Result (MEASURED, `engine.txt` A–C):**
- Fold-back, f_src × transposition → beyond Nyquist: legacy up to **0.0 dB**, new worst **−57.8 dB** (a tone sitting exactly on a mip's Nyquist), typically −66 … −150 dB.
- Pitch: 99 keys, new max 0.496 ¢ (the zero-crossing meter's own resolution; legacy equal).
- Sample-rate conversion flatness 44.1→48 kHz, 20 kHz: legacy **−4.59 dB**, new **−1.36 dB**; 18 kHz −4.12 vs **−0.02**; 15 kHz −3.12 vs 0.00. 22.05→48 kHz: legacy −4.59 dB at 10 kHz.
- In-band transposition level is unchanged (0.0 dB where the true result is below ≈ 16 kHz): the new read is **not darker**.

## 4. Engine design (shared core: `SamplerEngine.swift`, `SamplerKernel.swift`)
- `PreparedSample` (control thread, allocation allowed): sanitises NaN/Inf, reverses, validates the loop (≥ 64 frames), bakes an equal-power loop cross-fade into the loop tail (forward loops), pads 48 frames each side, builds mips. Memory: ×1.88 of the raw buffer for unlooped samples (4 levels), ×1.00 looped (MEASURED, `engine.txt` G).
- `SamplerBank`: the zones of one track, sorted deterministically (low key, low velocity, slot, root).
- `SamplerEngine` (render thread only): 32 voices + 8 ghost slots; no allocation, no locks. A steal copies the victim into a ghost slot that fades in 3 ms (MEASURED: worst second difference 1.9e-4 against the tone's own curvature 1.3e-4 and 38× below a hard cut).
- Scheduling: `VoicePool.SchedEvent.samplerOn` fires between render segments exactly like every other voice — sample-accurate; the wall-clock shim is only kept for the iPad's AudioKit sampler (`samplerIsNative`).
- Stereo: mid/side into the track's existing mid and side buses, so stereo samples go through the effect chain exactly like the granular engine's width (L = mid + side).
- Bank hand-off: the control side keeps every replaced bank for 20 s, so the render thread can never drop a last reference (no deallocation on the audio thread); release times are capped at 8 s.
- Legacy read kept as a switch (`READ: LEGACY` on VOICE, per track) for A/B and for anyone who wants the old sound; project files from before SMPL v2 load with the new read (a deliberate improvement; see §10 for what stays identical).

## 5. Looping, envelopes (MEASURED `engine.txt` H)
- Plain loop with a period that does not divide the loop: worst sample step 21.6× the tone's own; 25 ms cross-fade 1.00×; ping-pong 1.00×.
- ATTACK 0–2 s and RELEASE 0–8 s, exponential knob law; defaults 1 ms / 5 ms (the old values); AUTO SAMPLE sets RELEASE 120 ms. ONE-SHOT ignores note-off and gate-off.
- **POLYHARMONICON DESIGN CHOICE**: ping-pong loops read real neighbouring audio near the turn-around instead of mirrored audio (a small spectral error at the turn, not measured as audible; documented).

## 6. WEB / application audio capture on PipeWire (MEASURED)
Not acoustic capture: a PipeWire capture stream linked to what the system already routes.
- INPUT: a capture device. WEB/APP: one application's playback stream, `target.object` = that stream node's `object.serial` (found with `pw-dump`, class `Stream/Output/Audio`). SYSTEM: a sink's monitor (`stream.capture.sink=true`, target = sink).
- Experiment (null sink + `pw-play`): `pw-record --target <app stream serial>` returned the application's audio exactly (peak 0.300 for a 0.3 tone) and `--target <sink> -P stream.capture.sink=true` the same; both worked **without** disturbing the player.
- `PIPEWIRE_NODE` (used by the instrument to choose its *playback* sink and by the test rigs) overrides the target of every stream in the process: a capture stream created under it reported `defined target not found`. `pcap_start` lifts the variable while it creates its stream and restores it.
- Loss: with `node.dont-fallback` + `node.dont-reconnect` the stream goes to an error/unconnected state when the player exits ("defined target not found" after 1.2 s in the experiment) and **never** silently re-routes to another source; the session reports SOURCE LOST and keeps the take recorded so far. Reconnect = refresh the list, arm again (tested, §8).
- Rate/channels: the stream asks F32 / 2 ch / 48 kHz and PipeWire's adapter converts a 44.1 kHz, mono or 5.1 source. Mono sources arrive as identical channels and are stored mono.
- Memory: a fixed ring of 120 s × 48 kHz × 2 × 4 B = 46 MB while armed, allocated off the PipeWire thread; takes end at 116 s (`RING FULL · STOPPED`). The PipeWire thread only writes the ring and a few atomics; nothing on the render thread knows PipeWire exists. Linux-only code lives in `CPolyAudio/pcap.c`, `Capture.swift`, `SamplerWorkflow.swift`; the shared core only sees finished buffers (`commitCapturedAudio`).
- Self-feedback: APP never lists Polyharmonicon; SYSTEM flags a sink that Polyharmonicon is currently playing into (`INCLUDES POLYHARMONICON`, from the `pw-dump` link list). RESAMPLE is an explicit internal tap (`ResampleTap`, a lock-free stereo ring indexed by the render clock) — chosen, never accidental.
- This captures audio the user is already playing. It does not download, rip, read URLs or touch DRM.

## 7. Capture workflow, AUTO SAMPLE, MULTI-SAMPLE (POLYHARMONICON DESIGN CHOICE)
- Capture → `Sample` (full buffer kept; START/END carry the silence trim at −50 dB re the take's own peak with 3 ms preroll; GAIN carries the normalisation to −1 dBFS; ROOT from `SampleAnalysis.detectRoot` only when ≥ half the analysis windows are confident). Everything is non-destructive and reversible.
- AUTO SAMPLE: a note × velocity-layer plan from LOW/HIGH/STEP (HIGH always included), played one at a time. **Internal source** (another Polyharmonicon track, tapped post-FX) is deterministic: the note-on and note-off are scheduled on the render clock and the take is read back by clock index. **External** (MIDI OUT + a capture source) marks the capture ring before the note-on, keeps 150 ms preroll, waits for the tail + 100 ms, and trims by onset, so device latency does not matter. Takes are trimmed as they arrive; the library and the track are touched only at the end (or on KEEP): a cancelled or failed session changes nothing, a kept partial session adds only what exists, UNDO restores the previous zones (the samples stay in the library). The first take being silent aborts the session ("NO AUDIO"). One gain for the whole set keeps the relative dynamics (loud layer 18.8 dB above the soft layer in the e2e test). Session memory is bounded (480 MB refusal).
- MULTI-SAMPLE zones live on the track (`trackZones`, library samples can appear in several zones). Rules (tested, deterministic): inclusive key ranges; uncovered key → nearest root, tie → lower root; velocity range chosen by containment, else nearest range; overlaps → higher low-velocity first, then nearer root. `ZoneMapping.keyRanges` produces exactly the ranges the nearest-root rule would pick. One sample = one zone across the keyboard (old projects).
- Velocity: discrete layers vs equal-power cross-fade (MEASURED `engine.txt` D, two layers 9.5 dB apart): biggest loudness step per velocity step across the boundary 9.54 dB (discrete), 3.90 / 2.21 / 1.18 dB for a fade of ±4 / 8 / 16 steps. Default **0 (discrete)** because it is the conventional behaviour and the layers' own level difference is part of the instrument; the fade is one knob (VEL FADE).
- **Round-robin was not built**: with no recorded repeat sets there is nothing to alternate and nothing here measures a benefit; the zone model has room for it (several zones with the same ranges would be the natural carrier).
- Multisample vs one sample stretched (MEASURED `engine.txt` E, fixed-formant instrument, RMS harmonic-level error): one sample 13.9 dB mean over C2–C7, a recording per octave 3.5 dB, per 6 semitones 1.6 dB; exactly 0.00 dB at a root. The aim of the folder `07` is to hear that.

## 8. Tests (all in-repo; nothing was weakened)
Core XCTest (shared with iPad): `SamplerEngineTests` (24: pitch/root over 8 keys, sample-rate conversion, alias −101 dB vs legacy 0 dB, down-transposition flatness, continuity, stereo image, reverse/gain/attack, one-shot, end-of-sample, loop seam, ping-pong, release, invalid loop, zones & boundaries & shuffled input determinism, nearest root, velocity cross-fade equal power, per-zone pitch, steals, silence/DC/NaN/extremes, memory bound, queued path, TUNE, drum-player sinc), `SampleAnalysisTests` (8), `ZoneMappingTests` (5), `FXMixEndpointTests` (7). Whole core: 196 tests, 0 failures.
Instrument level (C through the real bridge): `linux/tests/sampler.sh` (import → exact pitch at 4 keys, 15 kHz octave-up removal −87.5 dB, stereo image, loop sustain, zones/tie/velocity layers, pad playing the multisample, save → **new process** reload, a project with every SMPL v2 key stripped, missing sample files), `autosample.sh` (plan, refused source = target, cancel changes nothing, KEEP partial, UNDO, 6 zones, pitches within 30 ¢, dynamics), `fx_mix` (§10), `capture_pipewire.sh` (APP, SYSTEM, loss, reconnect, AUTO SAMPLE through MIDI → a stand-in ALSA-sequencer synth → PipeWire → capture, self-feedback guard, render cost while capturing), `sampler_bench.c`.
Known limit of the tests: pitch detection is verified on synthetic periodic material (sine, saw, missing-fundamental) and rejects noise; it has not been run on a corpus of real instruments.

## 8b. A bug found by the bigger suite (not in the sampler)
Adding tests changed the heap layout and exposed a pre-existing out-of-bounds read in QUANTA (`GranularQuanta.swift renderGrain`): a grain with a very high read speed on a short sample walked past the 4 guard samples into neighbouring heap memory, so `testRandomAndExtremePatchesStayFiniteBoundedAndDenormalFree` failed (output pinned at the ±6 clamp) in some suite orderings and passed alone. The read position is now clamped to [0, count−2] (ring reads wrap with a floor); audio inside the region is unchanged, the test is untouched and passes in every ordering tried.

## 9. Cost (MEASURED)
Lab (`engine.txt` F, one core, 256-frame blocks, % of the 5.33 ms budget, mean / p99): 1 voice 0.04 %; 32 voices stereo +7 st 2.6 % / 2.8 %; mip level 2 at +24 st 0.8 % / 2.4 %; looped wide kernel at +19 st 2.7 % / 2.8 %; 96 kHz engine 5.4 % / 5.5 %; the legacy read for comparison 0.4 %. Whole instrument (`sampler_bench.c`): 32 voices 4 % / 5 %; + TAPE ECHO + HALL 6.6 % / 8 %; + SR-1 6.6 % / 9.4 %; 4 sampler tracks, 44 held voices, delay + reverb each, SR-1: 13 % / 19 % (worst 20 %). AUTO SAMPLE recording over that: mean 14 %, worst 32 % — the worst block is the offline harness running the main-thread state machine inside the timed call; on the real render thread only the tap's ring write runs.

## 10. TRUE 100 % WET effects
Rule: for every effect with MIX, 0 = dry only, 100 = wet only, zero dry, and no zipper in between.
Mix laws (unchanged by this pass): reverb family and the legacy engines `out = dry·(1−m) + wet·m`; delay family `wet = min(1, 2m)`, `dry = min(1, 2(1−m))`; distortion/bit-crusher inline mixes.
Causes of dry at MIX 100 found and fixed *at their level*:
1. **The side bus bypassed the effect chain.** Granular scatter, unison/drum pan and FM width were added after the FX in `VoicePool`, so a track at MIX 100 still had its stereo dry component. Now `TrackFXProcessor.process(…, side:)` folds the side signal into the chain's input (L = mid·gl + side, R = mid·gr − side) and the chain processes it as a stereo signal; `VoicePool` adds nothing after the chain.
2. **Smoother start/stall.** The MIX smoother started at 0 and the legacy PING-PONG / SLAPBACK v1 / MULTI-TAP v1 engines (and the PHShaper's) ramped from dry when an effect was created or re-activated, leaking 3–5 % dry; `primeMix` (start AT the knob), `settleMix` (snap exactly onto 0 / 100 once within 0.2 %) and `rearm()` (re-created slots) fix it. The family wrappers snap exactly when |target − smoothed| < 1e-3. Mix changes are still smoothed.
The legacy engines' `process` code is untouched (the hash checks against git HEAD stay bit-identical); only how the slot *starts* changed. Two existing tests (`…OldSlotThroughTheTrackProcessorMatchesTheFirstEngine`, reverb and delay) compare the slot with a bare engine; their reference now starts at the slot's MIX (`primeMix`), because the old reference encoded the bug. No assertion was loosened.
Regression: `FXMixEndpointTests` (7, through the real `TrackFXProcessor`, including intermediate MIX and the side bus) and `tests/fx_mix.c` (17 modes through the real instrument: after settling, the dry click's projection inside the first 15 ms is < 0.001 at MIX 100; MIX 0 has nothing after the click; MIX 50 has both).
Scope: the effects that expose a MIX in the FX chain at the time of this pass are reverb (8 modes), delay (9 modes), the distortion types that mix inline (`PHShaper`) and the bit crusher; all are in `FXMixEndpointTests` (COMPRESSION has no MIX control). Any future effect that adds a MIX must add itself there.

## 11. Compatibility
- Old projects/presets: no zones key → every sampler track is one zone across the keyboard, read with the new kernel (pitch identical, brighter/cleaner top end — an intentional fix, `READ: LEGACY` restores the old read), 1 ms / 5 ms envelope, no loop, mono. Tested with every SMPL v2 key stripped from a saved project.
- Missing files: the sample stays in the library, silent, shown `FILE MISSING`; the project still loads.
- New files are additive: `Sample` gained optional keys; `fileRelativePathR` stores the right channel as its own mono WAV through the existing writer (so the iPad's file code needs no change).
- Safety: `purgeUnreferencedSampleFiles` now **parks** unreferenced WAVs in `Samples/Unreferenced/` instead of deleting them.

## 12. Real-time safety
Render thread: no allocation (voices are structs of references to banks the control side keeps alive), no locks (commands arrive through the existing try-lock queues and scheduled events), no file IO, no PipeWire calls, no decoding, no UI. Control thread: preparation, analysis, WAV IO, `pw-dump`. PipeWire thread: ring writes. Bounded memory: capture ring 46 MB, AUTO SAMPLE 480 MB, prepared samples ×1.88.

## 13. What needs ears
The folder `~/Music/Polyharmonicon Sampler listening tests/` (its README says what to hear first). Open questions only ears can settle: default velocity fade (0), default RELEASE of AUTO SAMPLE (120 ms), whether ±8 vs ±16 velocity steps is the nicer fade, whether the mip half-band at 0.485 fs is audible on very bright material, ping-pong turn-around, loop cross-fade default.
