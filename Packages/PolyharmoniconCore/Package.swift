// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PolyharmoniconCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PolyharmoniconCore", targets: ["PolyharmoniconCore"])
    ],
    targets: [
        .target(name: "PHAtomics"),
        .target(name: "PHDrone"),     // self-contained C DSP (could ship alone as a plugin core)
        .target(name: "PolyharmoniconCore", dependencies: ["PHAtomics", "PHDrone"]),
        .testTarget(name: "PolyharmoniconCoreTests", dependencies: ["PolyharmoniconCore"])
    ]
)
