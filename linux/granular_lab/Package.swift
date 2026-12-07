// swift-tools-version:5.9
import PackageDescription

// GRANULAR lab: offline measurements of the granular engine — the existing (CLASSIC) Grainer and the new QUANTA voice:
// grain clock accuracy, onset latency, aliasing, clicks, level vs density, pitch/formant behaviour, windows, stereo, material tests,
// robustness, benchmark. Not part of the instrument build.
let package = Package(
    name: "GranularLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "granular-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
