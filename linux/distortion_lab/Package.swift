// swift-tools-version:5.9
import PackageDescription

// DISTORTION lab: audit of the first distortion / bit-crusher processors, candidate mechanisms for TAPE SATURATION / DISTORTION / FUZZ / BIT CRUSH,
// oversampling and ADAA measurements, and the measurements, benchmarks and listening renders of the shipping family (PolyharmoniconCore).
// Not part of the instrument build.
let package = Package(
    name: "DistortionLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "distortion-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
