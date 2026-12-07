# Polyharmonicon

A groovebox for Linux and macOS: a sequencer, synthesizers and a tape machine in one hardware-style instrument.

![The Polyharmonicon desktop faceplate: patterns and tracks on the left, the PLAY surface with scale pads in the middle, the SR-1 tape machine on the right](docs/img/desktop.png)

- **Sequencer:** 16 patterns, 16 / 32 / 64-step views, micro-timing, a pattern chain, and a generative
  engine.
- **Engines:** subtractive (SUB), wavetable (WAVE), FM, granular (GRAN), a sampler, and 16-voice drum tracks.
- **Chords:** chord tracks with real chord names, scale and chord pads, and tracks that can follow the chords.
- **FX and mix:** six insert effects per track, eight channels plus master with meters.
- **SR-1 tape machine:** the output is recorded through a model of a 2-inch studio tape machine, with DRIVE and
  15 / 30 IPS.

The engine is written in Swift (`Packages/PolyharmoniconCore`). The faceplate is Qt/QML (`linux/ui`), and both
desktop builds share it.

## Build and run

**Linux** (built on Arch, Wayland). Needs `swift` 6.x, `qt6-base`, `qt6-declarative`, `pipewire` and `alsa-lib`.

```sh
cd linux
./run.sh        # builds on first run, then launches
./check.sh      # unit tests and headless instrument tests
```

**macOS** (Apple Silicon, macOS 14+). Needs the Xcode command-line tools and Qt 6 (Homebrew `qt`).

```sh
./macos/build.sh
./macos/run.sh
```

More detail: [`linux/README.md`](linux/README.md) and [`macos/README.md`](macos/README.md). The `*_lab` folders hold
the measurement, benchmark and listening-render tools behind each engine, and the `*_DSP_RESEARCH.md` files hold the
research.

## Licence

[AGPL-3.0](LICENSE). The fonts in `macos/fonts` keep their own licences (see that folder).
