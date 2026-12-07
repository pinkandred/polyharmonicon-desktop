# Physical fidelity validation

Screenshots, runtime snapshots, logs and pre-edit backups named below are local validation evidence excluded from source control. Production visual assets and reusable tests are preserved in the repository.

The live QML build uses generated component assets for the warm cream chassis, opt-in physical keys, rotary encoder caps, reel flanges and head assembly. SR-1 has separated rotating reels, continuous exposed tape, moving guide shafts, physical switches and audio-driven damped VU needles. Both faceplate logos now use the reference's connected rounded lobes. No bridge, Swift, DSP, sequencing, generative, CHORD/FOLLOW or persistence sources were changed by this pass.

Current native material preview with SR-1 on (`material-native-on-1.png`, local evidence), idle preview (`material-native.png`, local evidence), concept/current SR-1 comparison (`material-sr1-comparison.png`, local evidence), engine knobs (`material-engine.png`, local evidence), [generated assets and full prompts](ASSETS.md), material-pass scope audit (`material-scope-check.json`, local evidence).

## Product-photography material pass

Six additional built-in image_gen production assets provide actual wood grain, domed brass fasteners, machined reel hubs/flanges, satin encoder caps and substantial key caps. Cream panel edges have narrow upper highlights, lower side walls and layered contact shadows. SR-1 has shaded deck recesses, mounted head/hub shadows, fastened plaque and recessed illuminated meter faces with glass reflections. Component positions, label typography and existing rotation, tape travel, needle ballistics and control behavior are unchanged.

Only nine physical-rendering QML files plus the resource bundle changed in this follow-up. The scope audit verifies every original asset is retained and Main.qml is identical outside its two existing wood-rail paint blocks. All 12 sampled protected regions are pixel-identical in the software renderer. GPU comparisons have sparse one-channel-value rounding differences (maximum 1/255); protected sources and geometry remain unchanged.

The final full desktop runs in both GPU and software renderers passed all checks except three SOUND startup binding errors: `SoundWS.qml:52`, reading `ARP` from an undefined page object. The same errors reproduced for melodic, chord and drum tracks in the original pre-pass visual build, whose SoundWS.qml is byte-identical. SOUND code and its behavior were left untouched. Explicit stderr logging makes these existing errors visible to the check harness.

Physical mechanics checks pass in both software and GPU renderers. The actual native Wayland application was launched and inspected at idle, during reel motion and after stopping. A separate live PipeWire run on a private null sink verified the existing post-tape level channels (0.0720 left, 0.0719 right in the saved sample) drive the enhanced VUs; snapshots show needle response and subsequent rest. The normal app was reopened without scripted actions.

GPU UI log (`logs/material-ui-gpu.log`, local evidence), software UI log (`logs/material-ui-software.log`, local evidence), original-build SOUND reproduction (`logs/material-baseline-sound.log`, local evidence), software shell check (`logs/material-software-shell.log`, local evidence), GPU mechanics (`logs/material-mechanics-gpu.log`, local evidence), software mechanics (`logs/material-mechanics-software.log`, local evidence), live VU sample (`material-live-levels.json`, local evidence).

## Results

| Check | Result |
| --- | --- |
| Core unit suite | 277 passed |
| Linux AppState unit suite, including existing CHORD/FOLLOW and generative work | 79 passed |
| Existing smoke, pads and classic UI checks | Passed |
| Full desktop UI suite | All checks passed except the intermittent MUTATE position assertion |
| Original visual build with the pre-pass user edits preserved | The same unchanged-position MUTATE assertion reproduced on trial 2; generative code and its test were left untouched |
| Remaining stages of the existing check.sh | Passed: CHORD/FOLLOW, generative, tape, FM, WAVE, GRAN, reverb, delay, distortion, sampler, routing, auto-sample, performance, legacy/bit-identity and applicable PipeWire checks |
| Final corrected physical component harness, software and GPU | Passed: mechanical rotation, speed, latch, needle response, tape visibility during start/run/stop, moving oxide texture |
| Final corrected tape controls, recording and responsive tests on GPU | Passed; no QML errors |
| Native Wayland launch and visual inspection | Passed: idle and two running SR-1 frames captured |
| git diff --check | Passed |

The complete check.sh invocation therefore is not all green: its desktop stage reports the pre-existing MUTATE assertion. Its remaining stages were resumed without modifying check.sh and completed successfully. Desktop log (`logs/desktop-ui.log`, local evidence), baseline reproduction (`logs/baseline-mutate.log`, local evidence), remaining stages (`logs/remaining-check-stages.log`, local evidence).

During the first verification run, overlapping bridge replacement caused two UI process crashes. Rebuilding and testing were separated afterward; the complete desktop rerun had no crash. The bridge was not rebuilt for the final cream, logo and exposed-tape corrections.

## Focused mechanics harness

```sh
QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software /usr/lib/qt6/bin/qml linux/tests/ui_physical.qml
QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_RHI_BACKEND=opengl /usr/lib/qt6/bin/qml linux/tests/ui_physical.qml
```

Normal application entry point remains `linux/run.sh`; the installed desktop launcher already points to it. No commit, push, reset, stash or user-file removal was performed.
