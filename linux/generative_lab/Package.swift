// swift-tools-version:5.9
import PackageDescription

// GENERATIVE SEQUENCING lab: drives the REAL AppState sequencer (step(), mutation, probability, ratchet, arp, FOLLOW)
// headlessly through @testable import (debug build) and taps the engine's scheduled-event queue to see exactly what
// would sound. Proposed models live only in this package. Not part of the instrument build.
let package = Package(
    name: "GenerativeLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconLinux")],
    targets: [
        .executableTarget(name: "generative-lab",
                          dependencies: [.product(name: "polyharmonicon_bridge", package: "PolyharmoniconLinux")])
    ]
)
