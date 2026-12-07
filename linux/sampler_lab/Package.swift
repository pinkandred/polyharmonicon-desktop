// swift-tools-version:5.9
import PackageDescription

// SAMPLER lab: audit of the first sampler (PortableExtras: varispeed, linear interpolation) and measurements of the new SamplerEngine —
// pitch, aliasing, interpolation, loops, voice stealing, zones, AUTO SAMPLE planning, sample analysis, CPU. Not part of the instrument build.
let package = Package(
    name: "SamplerLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "sampler-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
