// swift-tools-version:5.9
import PackageDescription

// REVERB lab: offline measurements of the existing (CLASSIC) reverb and of the new HALL / PLATE / SPRING / SHIMMER family:
// impulse responses, RT60 per band, echo density, ringing, stereo decorrelation, spring dispersion, shimmer pitch accumulation,
// stability, sample-rate consistency, CPU. Not part of the instrument build.
let package = Package(
    name: "ReverbLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "reverb-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
