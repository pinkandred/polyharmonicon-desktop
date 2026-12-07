# SR-1 nonlinear progression redesign — 4 October 2026

Implemented in the shared `Packages/PolyharmoniconCore/Sources/PolyharmoniconCore/SR1Tape.swift`. No plugin support or unrelated instrument behavior was changed. The user removed Softube from the acceptance dependencies; no Softube measurements or proprietary implementation claims inform this change.

## Problem and evidence

At actual live musical levels, the old medium knee contributed very little nonlinear shaping, then escalated sharply when driven. Actual Core Audio callback captures put the constructed full mix at −28.63 dBFS RMS / −14.59 dBFS peak with master .60. The live master is cubed before SR-1; offline ph_render does not apply that gain and was not used to establish operating level.

Controlled ablations showed that gain alone worsened high-level distortion, headroom alone weakened early behavior, and a broader magnetic knee with more headroom improved the progression. The existing record limiter then needed proportionate headroom. No extra saturation/compression stage was needed to obtain the measured improvement. Near-zero regularization avoids the extra high-order products of a raw fractional-power knee.

## Implementation

- Magnetic curve: `x / (1 + ((x*x + 1)^(p/2) - 1) / s^p)^(1/p)`, extended oddly. Unit slope at zero; limiting magnitude s.
- 15 IPS: s=14.3, p=1.4. 30 IPS: s=13.1, p=1.6. These are engineering tuning values, not a new tape-stock fit.
- Existing record-amplifier headroom: 12 → 24 model units. H2 coefficients unchanged.
- Record/medium oversampling: 4× → 16× using two additional copies of the existing halfband stage. Playback H2/transport remain 2×. Head/transformer/noise stages remain at base rate.
- Lookup domain: 64 → 256, retaining 1/128 spacing. This prevents the former lookup endpoint from truncating emphasized signals after the headroom change.
- Flush subnormal Float outputs only while tape is engaged. Fully dry bypass remains bit-exact.
- Update inaccurate source comments and replace the old tape-data-fit test with behavioral progression/aliasing guards.

The low-level calibration and DRIVE law are unchanged: −26 dBFS RMS model reference at DRIVE .40; DRIVE 0/.40/.65/.85/1 means −12/0/+6.667/+12/+16 dB record level, with inverse trim. More drive is not an automatic loudness increase. There is no program-dependent gain normalization.

## Measured results

48 kHz, default DRIVE .40, 1 kHz sine, peak input levels, noise/transport disabled:

| Metric | Old 15 / new 15 | Old 30 / new 30 |
|---|---|---|
| THD at −24 dBFS | .0751 / .1962% | .0488 / .1454% |
| THD at −6 dBFS | 7.0848 / 4.1940% | 7.7095 / 4.1083% |
| THD at 0 dBFS | 18.0421 / 9.1327% | 20.0376 / 9.7635% |
| Input span from .1% to 3% THD | 12.98 / 18.93 dB | 11.14 / 17.86 dB |
| Selected two-tone sidebands, −6 dBFS peak | −19.61 / −24.93 dBc | −22.26 / −28.09 dBc |

Two-tone measurement is 60 Hz + 7 kHz, RMS sum of 7 kHz ±60/120 Hz sidebands relative to the carrier, not standardized total IMD. Early sidebands increase; this is an audible tradeoff to judge, not automatically an improvement.

On identical saved live full-mix audio, master .60 / 30 IPS, the nonlinear residual after a best constant-gain fit against the processor's own low-level response changes from −51.22 to −43.88 dBc at normal DRIVE and −15.37 to −20.34 at extreme DRIVE. Crest reduction changes from .160 to .264 dB at normal and 4.704 to 3.279 dB at extreme. Normal behavior remains subtle and program-dependent.

Worst tested nonharmonic spur across 44.1/48/96 kHz, both speeds, 5,111/10,301/17,101 Hz:

- Normal DRIVE, −24 dBFS peak: −90.07 → −116.86 dBc.
- Maximum DRIVE, −6 dBFS peak: −13.41 → −48.42 dBc.

This is a large reduction, not a claim of zero aliasing at arbitrary overload. The 8× ablation only reached about −32.46 dBc in the extreme set; 16× was chosen after measuring its additional benefit and CPU cost. Replacing the lookup with the exact analytic curve did not cure the 4× problem; linearizing the medium greatly reduced it, isolating the dominant contribution.

No extra hiss, wow/flutter, head bump, H2, blanket lowpass, generic warmth stage, bias solver or hysteresis solver was added. Existing speed-specific filters and modulation coefficients remain intact. Internal rate changes slightly affect the realized upper-HF response and phase; at 48 kHz the settled impulse peak moves from 13 to 14 samples. This is not a constant group-delay claim.

## Evidence, validation and listening

Evidence archive (not included). Read `FINAL_REPORT.md` for exact final test/build outcomes and source hashes; `REPORT.md` is the original audit, `phase2/RESULTS.md` the intermediate ablations. Baseline source and raw data are preserved. Large generated data and source-derived experimental builds remain outside the checkout.

The installed Airwindows Tape VST2 was hosted and measured through its ordinary public plugin interface, at Slam/Bump .5/.5. Its default 1 kHz THD was .2444% at −24 dBFS and 1.575% at −6. It establishes that useful early behavior need not imply SR-1's former high-level distortion; it is not a fitting target. Public Airwindows source/documentation are separately identified in the original report. No reference algorithm was copied.

Focused tests guard bypass, progression, folded HF products, denormals, finite recovery, silence/noise, deterministic rendering and control switching. External tests cover multiple sample rates, stereo isolation/tails, raw spectra and CPU. The complete core suite has pre-existing unrelated golden-hash failures, reported explicitly in the final report.

Use `phase2/listening-material` for four matched 22-second files (clean, old, new, installed Airwindows) containing actual drums, bass and full mix. Use `phase2/audition-final` for identical live phrases at four DRIVE positions and both speeds. Every phrase is matched with one fixed gain to −23 LUFS; raw captures and gain logs are preserved.

The engineering target is earlier, gentler progression in the same machine. The listening question remains: when you bypass it at ordinary level, do you miss it? Measurements do not answer that for you.
