// swift-tools-version:5.9
import PackageDescription

// WAVE lab: offline measurements of the wavetable engine — the existing (CLASSIC) bank and the new WaveBank/WaveVoice:
// table audit, mip/alias, interpolation, scanning, phase, modulation, velocity, full voice, benchmark, listening renders.
// Not part of the instrument build.
let package = Package(
    name: "WaveLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "wave-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
