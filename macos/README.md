# Polyharmonicon — macOS desktop

This is the same desktop instrument as the `luna-audit-fixes` checkpoint
`8f9c1db261613a1e202106b8aa63055d28c5eb5e`. It builds the committed Qt/QML
faceplate from `linux/ui`, the existing desktop Swift bridge/instrument layer,
and the unchanged `PolyharmoniconCore` DSP. It does not build the iPad target.

## Build and launch

Needs Xcode command-line tools / Swift and Qt 6 with Quick/QML (Homebrew `qt`).
Verified here with Apple Silicon, Swift 6.3.2, Qt 6.8.2 and Xcode's macOS 26.5 SDK.
The application bundle targets macOS 14+, matching this installed Qt build.

```sh
./macos/build.sh
./macos/run.sh
```

Or open `macos/build/PolyharmoniconDesktop.app` in Finder. The development bundle
contains the Swift bridge, Qt frameworks/plugins/QML imports, physical assets and
faceplate fonts, and is signed ad hoc. It is not a notarized release.
`QMAKE=/path/to/qmake` selects a different Qt installation.

Qt 6.8's old build metadata needs two local compatibility settings for Xcode 26:
include `arm_acle.h` on ARM and omit the obsolete AGL framework linkage. Those
settings are confined to `macos/polyharmonicon.pro`.

## Platform boundary

The historical `Packages/PolyharmoniconLinux` package name remains stable. Its
manifest selects different C implementations of the same audio/MIDI ABI:

- Linux: existing `pa.c` / `pcap.c` (PipeWire) and `pm.c` (ALSA), unchanged.
- macOS: `pa_macos.c` (Core Audio DefaultOutput AudioUnit) and `pm_macos.c`
  (CoreMIDI, virtual In/Out endpoints, device discovery and scheduled output).

Audio renders through the same Swift VoicePool, engines, effects, master and SR-1
callback at 48 kHz. DefaultOutput converts to the hardware rate. The device owns
its buffer size; the Linux 256-frame request does not force global Mac settings.
CoreMIDI host ticks are converted at the backend boundary to/from the desktop's
monotonic nanosecond clock. Physical MIDI devices and long-running sync still
need a hardware check; the native virtual loopback smoke passes.

`POLYHARMONICON_DESKTOP` prevents Apple-framework availability from inadvertently
enabling the iPad SwiftUI/AVAudioEngine/CoreMIDI host inside the desktop target.
The shared instrument logic and DSP are preserved; the flag is not set by Xcode's
iPad target. The Qt state-notification shim remains the desktop source of revisions.

The macOS data root is `~/Library/Application Support/polyharmonicon`.
`XDG_DATA_HOME` still overrides it for isolated tests or portable data. Linux keeps
its existing XDG default. Project schema, relative sample paths and WAV storage
remain shared. Projects can be transferred with their referenced Samples files;
there is no automatic migration from another target's data directory.

## First-pass limits

External INPUT / WEB/APP / SYSTEM capture is explicitly unavailable. There is no
fake audio source and no PipeWire discovery process on macOS. Internal RESAMPLE,
internal auto-sampling, sample WAV import, output bounce and SR-1 recording retain
the shared implementation. External MIDI auto-sampling also needs input capture.
Native input and system/app capture (including appropriate macOS permissions),
audio device-change recovery and real-device MIDI/sync checks remain parity work.
The existing desktop's plugin/other capability gaps remain as they were.

The UI layout and physical assets are unchanged. STRUM now uses the macOS-only
smoked-glass optical-excitation design described in [STRUM.md](STRUM.md). The SOUND library width
binding has one initialization guard for this Qt runtime; its settled layout is
identical. The Linux font families are bundled only for the macOS app; see
`fonts/README.md` and the included licenses before distributing a release.

## Focused checks

The macOS STRUM optical-excitation design and its focused gesture checks are documented in
[STRUM.md](STRUM.md).

```sh
python3 macos/tests/ui_smoke.py
python3 macos/tests/audio_smoke.py
clang -std=c11 \
  -I Packages/PolyharmoniconLinux/Sources/CPolyAudio/include \
  -I Packages/PolyharmoniconLinux/Sources/CPolyMIDI/include \
  macos/tests/backends.c \
  Packages/PolyharmoniconLinux/Sources/CPolyAudio/pa_macos.c \
  Packages/PolyharmoniconLinux/Sources/CPolyMIDI/pm_macos.c \
  -framework AudioToolbox -framework CoreMIDI -framework CoreFoundation \
  -o macos/build/verification/backends
./macos/build/verification/backends
PH_OFFLINE=1 swift test -c release --package-path Packages/PolyharmoniconLinux \
  --scratch-path macos/build/swift \
  --filter 'SixteenTrackTests|DeriveOctaveTests|GenerativeFeatureTests.testDeriveWritesALinkedVoiceThatFollowsItsSource|ChordFollowTests.testFollowUnderstandsChromaticAndBorrowedChords'
```

UI checks use the real visible desktop and its existing script/pointer interface;
logs, state dumps and screenshots go to ignored `macos/build/verification`.
Audio checks render through actual Core Audio callbacks, write a finite non-silent
SR-1 WAV, and capture internal resampling. The native backend check uses temporary
CoreMIDI endpoints and silent audio output. Swift checks cover 33 existing
instrument regressions; two long test expressions were split solely to satisfy
this Swift compiler's type checker, without changing their assertions.

Linux was inspected for unchanged backend sources/build settings, but was not
rebuilt on this Mac. No historical DSP lab/release test sweep is required here.

## Changed files in this port

- `macos/build.sh`, `macos/run.sh`, `macos/polyharmonicon.pro`, this README,
  `macos/fonts/` (six font files, licenses and provenance), and `macos/tests/`
  (`backends.c`, `audio_smoke.py`, `ui_smoke.py`).
- `Packages/PolyharmoniconLinux/Package.swift` selects platform backend sources.
- New `Sources/CPolyAudio/pa_macos.c`, `pcap_macos.c` and
  `Sources/CPolyMIDI/pm_macos.c` beneath that package.
- Its `Sources/PolyharmoniconInstrument/{Capture,SamplerWorkflow,Storage}.swift`
  expose the capture gap and select the Mac data directory.
- `AppState.swift`, `AppState+Drawing.swift`, `Sampler.swift` add desktop build guards.
- `linux/main.cpp` loads app-local fonts on Mac; `linux/ui/SoundWS.qml` adds the
  single initial binding guard.
- `GenerativeFeatureTests.swift` and `GenerativeFoundationTests.swift` beneath the
  desktop package tests receive only the type-checker expression splits.

`PolyharmoniconCore`, the physical UI assets, Linux C backends and Linux build
scripts/configuration have no port changes. The unrelated modified
`linux/reverb_lab/results/plots/ir_SPRING_v1.png` is outside this port and was left
untouched. Work is uncommitted at the exact checkpoint; no push was performed.

API references used for the device boundary: [Apple DefaultOutput](https://developer.apple.com/documentation/audiotoolbox/kaudiounitsubtype_defaultoutput), [Apple render callback](https://developer.apple.com/documentation/audiotoolbox/aurendercallback), [CoreMIDI packet timestamps](https://developer.apple.com/documentation/coremidi/midipacketlist), and [Qt macOS deployment](https://doc.qt.io/qt-6/macos-deployment.html).
