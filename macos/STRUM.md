# STRUM — excitation beneath smoked glass

The macOS STRUM control retains its original bounds, placement, controls, gesture
calls and accepted-note notification. This pass changes only its optical material
and cosmetic response. Audio, voice selection, note timing, STRUM/HOLD decisions,
the shared Linux strip and surrounding faceplate are unchanged.

## Imagined 1966 construction

One recessed petrol-black smoked-glass window covers an opal light guide. A
concealed bank of incandescent excitation lamps feeds overlapping optical
chambers, with a pale seafoam phosphor coating retaining a little energy. Analog
sensing drives the nearby feeds; the musical circuit supplies an additional
localized excitation when it accepts a voice articulation. This is an imagined
industrial mechanism, rather than a claim about a historical manufactured device.

At rest the feed points and septa disappear completely. A subdued fixed surface
reflection, sharp absorbing edges and inner shading describe the glass. When
energized, the buried illumination has a softer focus. Small, offset septum
shadows become visible only inside the bloom; they never outline a row of cells.

## Touch, movement and music

Contact begins charging in the input event and grows rapidly into a compact,
rich seafoam bloom with a warm ivory core. The hot component is composited above
all opal diffusion so overlapping feeds cannot muddy it. Most of the strip stays
dark; restraint comes from the area excited, not a low light-output ceiling.

The electrical/lamp response rises with a roughly 30 ms time constant and falls
with a roughly 78 ms constant. Neighboring feeds share optical influence. Tiny
fixed response tolerances vary by 3.5%, without flicker, random drift or breathing.
A held finger settles into steady illumination and the update timer stops.

Movement transfers the excitation to the new position. The small dwell-weighted
energy deposited between pointer samples keeps fast travel optically continuous.
A slower material reservoir rises in roughly 60 ms and decays with a roughly
105 ms constant. Fast motion leaves a short wake; reversal overlaps newly heated
material with the previous region's residual energy. These visual states never
quantize, defer or generate musical input.

Accepted musical degrees excite the corresponding internal region through the
existing `panel.strumNote` signal. They charge a separate reservoir rather than
setting visible opacity instantly. The additional response rises in about 26 ms,
adds ivory heat and seafoam density, slightly broadens the core, then dissipates.
Repeated events saturate the reservoir instead of accumulating into flashes.
No visual event is predicted from pointer crossings or a playback clock.

On release, hot emission disappears faster than the stored seafoam component:
nonlinear lamp emission and the separate material reservoir change the bloom's
color and shape while it dissipates. This is not one uniform opacity fade. Most
visible energy dies within a few tenths of a second; the final small residual
reaches exact zero and stops the timer. Rapid retouch preserves residual energy.

## Rendering and changed files

The renderer uses 32 concealed feeds, two cached static SVG diffusion profiles,
ordinary Qt Quick image quads, short gradients and lightweight arrays. It has no
Canvas, particle system, custom shader, blur passes, simulation grid or procedural
plasma. There are no LED points, colored sequences, neon edges or surface cursors.
The SVGs encode optical falloff and are rasterized once into shared textures.

- `ui/StrumOpticalCells.qml`: concealed feeds, continuous diffusion, thermal and
  phosphor response, dwell-weighted travel and accepted-note excitation.
- `ui/StrumStrip.qml`: restrained continuous glass finish; original geometry and
  musical calls preserved.
- `ui/optics/{opal,ivory}.svg`: fixed seafoam and warm-ivory diffusion profiles.
- `gen_qrc.py`: embeds the two optical material assets in the Mac resource map.
- `tests/tst_strum.qml`: contact, locality, stationary settling, nonlinear
  persistence, movement, reversal, musical bloom, saturation, retouch and ends.
- `tests/strum_smoke.py`: actual application gestures, articulation captures,
  rapid retouch/repeated strums, original bridge decisions and live audio.
- `tests/strum_pixels.swift`: active-light strength and exact return-to-dark checks,
  plus cropped captures for close inspection.
- `README.md` and this report: documentation.

## Focused verification

Run these sequentially: both QtTest and the app gesture smoke open native windows,
and taking focus away during a held gesture correctly cancels contact. Keep the
app in the foreground while the smoke runs; it now runs the pixel check itself,
so a canceled gesture cannot silently pass on state/audio checks alone.

```sh
./macos/build.sh
qmltestrunner -input macos/tests/tst_strum.qml \
  -o macos/build/verification/optical-tests.txt,txt
python3 macos/tests/strum_smoke.py
```

The actual app smoke captures dormant, first touch, stationary touch, slow drag,
fast sweep, reversal, individual note rise/bloom, repeated strums, release and
rapid release/retouch in the complete Polyharmonicon faceplate. It compares the
strip bounds against the original pre-overhaul capture, checks the original
accepted-degree decisions and repeat suppression, and records finite, non-silent
STRUM audio through actual Core Audio callbacks. The pixel check requires a strong
held core and identical dormant pixels after normal release, rapid taps and HOLD.

Screenshots, crops, state dumps, live audio and logs are in the ignored
`macos/build/verification/smoked-glass` directory. The implementation was inspected
in the full UI and iterated to strengthen the ivory core, hide separate feed
points, soften buried septa and keep fast travel continuous.

Completed verification: the final application builds and passes signature
verification. All seven QtTest results pass (five focused cases plus setup and
cleanup). The foreground app smoke and integrated pixel checks pass every
captured gesture, with no QML warnings, unchanged original strip geometry, and
exact dormant equality after release, repeated taps and HOLD. Held optical-core
luminance reaches 0.860 versus 0.138 for the brightest dormant glass reflection.
Actual Core Audio recorded 358,887 finite stereo frames with RMS 0.016077.
Original bridge decisions and the unchanged MouseArea/controls were also checked.

The focused scene-graph trace, with sequencing and continuous strumming active,
records 218 frames: 8 ms at the 95th percentile for rendering, 18 ms at the 95th
percentile for active GUI frame intervals, and a 29 ms maximum including startup.
These are local measurements; logs and the timing summary accompany the captures.

No commits or pushes.
