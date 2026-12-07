// swift-tools-version:5.9
import PackageDescription

// DELAY lab: offline measurements of the first delay engine (PING-PONG / SLAPBACK v1 / MULTI-TAP v1) and of the new family
// TAPE ECHO · MULTI-TAP · SLAPBACK · REVERSE · PITCH SHIFT · GRANULAR: timing, impulse responses, repeat evolution, pitch accuracy,
// seams, grain statistics, stability, CPU. Not part of the instrument build.
let package = Package(
    name: "DelayLab",
    dependencies: [.package(path: "../../Packages/PolyharmoniconCore")],
    targets: [
        .executableTarget(name: "delay-lab",
                          dependencies: [.product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")])
    ]
)
