// swift-tools-version:5.9
import PackageDescription

// Desktop host and C ABI for the shared Qt/QML front panel. The historical package name
// stays stable; only the C device backends differ between Linux and macOS.
#if os(macOS)
let audioSources = ["pa_macos.c", "pcap_macos.c"]
let midiSources = ["pm_macos.c"]
let audioExcluded = ["pa.c", "pcap.c"]
let midiExcluded = ["pm.c"]
let audioCSettings: [CSetting] = []
let audioLinks: [LinkerSetting] = [.linkedFramework("AudioToolbox")]
let midiLinks: [LinkerSetting] = [.linkedFramework("CoreMIDI"), .linkedFramework("CoreFoundation")]
#else
let audioSources = ["pa.c", "pcap.c"]
let midiSources = ["pm.c"]
let audioExcluded = ["pa_macos.c", "pcap_macos.c"]
let midiExcluded = ["pm_macos.c"]
let audioCSettings: [CSetting] = [.unsafeFlags(["-I/usr/include/pipewire-0.3", "-I/usr/include/spa-0.2", "-D_REENTRANT"])]
let audioLinks: [LinkerSetting] = [.linkedLibrary("pipewire-0.3"), .linkedLibrary("pthread")]
let midiLinks: [LinkerSetting] = [.linkedLibrary("asound"), .linkedLibrary("pthread")]
#endif

let package = Package(
    name: "PolyharmoniconLinux",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "polyharmonicon_bridge", type: .dynamic, targets: ["PolyharmoniconInstrument"])
    ],
    dependencies: [
        .package(path: "../PolyharmoniconCore")
    ],
    targets: [
        .target(
            name: "CPolyAudio",
            exclude: audioExcluded,
            sources: audioSources,
            cSettings: audioCSettings,
            linkerSettings: audioLinks
        ),
        .target(
            name: "CPolyMIDI",
            exclude: midiExcluded,
            sources: midiSources,
            linkerSettings: midiLinks
        ),
        // The iOS instrument layer (AppState & friends) compiled unchanged on Linux: the sources are
        // symlinks to the files the iPad app builds, plus small shims for what only Apple ships.
        .target(
            name: "PolyharmoniconInstrument",
            dependencies: ["CPolyAudio", "CPolyMIDI", .product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")],
            swiftSettings: [.define("POLYHARMONICON_DESKTOP")]
        ),
        // AppState-level regression tests (CHORD suggestions, FOLLOW, chord sources, persistence), headless.
        .testTarget(
            name: "PolyharmoniconInstrumentTests",
            dependencies: ["PolyharmoniconInstrument", .product(name: "PolyharmoniconCore", package: "PolyharmoniconCore")]
        )
    ]
)
