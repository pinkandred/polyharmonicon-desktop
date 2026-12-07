// swift-tools-version:5.9
import PackageDescription

// Subtractive synth lab: offline measurements, model comparisons, benchmark and listening-test renders for the
// SUB engine's analog voice (PolyharmoniconCore/AnalogVoice.swift). Not part of the instrument build.
let package = Package(
    name: "SynthLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "synth-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
