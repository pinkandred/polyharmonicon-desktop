// swift-tools-version:5.9
import PackageDescription

// CHORD + FOLLOW lab: drives the REAL AppState (suggestion engine, FOLLOW snap/transpose, voice-leading) through
// @testable import (debug build), plus pure-Swift experiment models. Not part of the instrument build.
let package = Package(
    name: "ChordFollowLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconLinux")],
    targets: [
        .executableTarget(name: "chord-follow-lab",
                          dependencies: [.product(name: "polyharmonicon_bridge", package: "PolyharmoniconLinux")])
    ]
)
