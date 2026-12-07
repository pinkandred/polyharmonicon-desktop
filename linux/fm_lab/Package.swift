// swift-tools-version:5.9
import PackageDescription

// FM lab: offline measurements, theory checks (Bessel), model comparison, benchmark and listening-test renders
// for the FM engine (PolyharmoniconCore/M2DXCore.swift CLASSIC, FMPrism.swift PRISM). Not part of the instrument build.
let package = Package(
    name: "FMLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "fm-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
