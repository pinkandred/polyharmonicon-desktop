// swift-tools-version:5.9
import PackageDescription

// SR-1 tape lab: offline measurements, benchmark and listening-test renders for the SR-1 tape path
// (PolyharmoniconCore/SR1Tape.swift). Not part of the instrument build.
let package = Package(
    name: "TapeLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "tape-lab", dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
