pragma Singleton
import QtQuick
import QtCore

// Orbit desktop palette. Shared token names keep existing editor bindings intact.
QtObject {
    property real designW: 1672              // window width in design units (layout decisions)
    property real u: 1                       // px per design unit; bound by Main.qml
    // The finish belongs to this desktop, independent of songs and transport.
    readonly property Settings preferences: Settings {
        location: StandardPaths.writableLocation(StandardPaths.AppConfigLocation) + "/polyharmonicon-faceplate.ini"
        property string finish: "Orbit"
    }
    readonly property var finishes: [
        { name: "Orbit", shell: "#C2BBD5", glass: "#211B32", key: "#F6F2E9", root: "#CBC1EB", lamp: "#E1FC53", light: "#E4FF60", reel: "#E9E5F2", note: "#F598A0" },
        { name: "1966", shell: "#E5CAA0", glass: "#092B2C", key: "#FFF0CF", root: "#E7BC79", lamp: "#FFC05A", light: "#71F3D9", reel: "#D7B16B", note: "#EF9981" },
        { name: "Lagoon", shell: "#8DD2C5", glass: "#142D4B", key: "#EFF9F0", root: "#98DDDA", lamp: "#FF9B70", light: "#95F7E8", reel: "#C5F2E8", note: "#FFCB76" },
        { name: "Sorbet", shell: "#F5A799", glass: "#431E37", key: "#FFECD9", root: "#FFBB91", lamp: "#FFE979", light: "#FFDF86", reel: "#FFD4BB", note: "#89E2D0" },
        { name: "Glacier", shell: "#B1CFF3", glass: "#172554", key: "#F4F7FF", root: "#94B8FC", lamp: "#8EFAEB", light: "#97FFF1", reel: "#DEECFE", note: "#FBABDA" },
        { name: "Nocturne", shell: "#182943", glass: "#071525", key: "#E6E7DD", root: "#80CBC9", lamp: "#FFB489", light: "#93F5E8", reel: "#D48A61", note: "#7DE2D7" }
    ]
    readonly property var finish: finishes.find(f => f.name === preferences.finish) || finishes[0]
    readonly property bool orbit: finish.name === "Orbit"
    readonly property bool night: finish.name === "Nocturne"
    readonly property color panelPrint: night ? "#F6D6B9" : ink
    readonly property color panelDetail: night ? "#B6D5E2" : inkSoft
    readonly property color shell: night ? "#A9BFD0" : finish.shell
    readonly property color keyFace: finish.key
    readonly property color rootFace: finish.root
    readonly property color darkKey: orbit ? "#49415C" : lighter(petrolLo, 0.16)
    readonly property color shellShadow: darker(shell, 0.26)
    // faceplate
    readonly property color creamHi: "#F2E7CE"
    readonly property color cream: "#DED1B6"
    readonly property color creamLo: "#CABC9F"
    readonly property color creamEdge: "#948366"
    readonly property color creamShade: "#B9A57C"
    readonly property color ink: orbit ? "#272139" : petrolLo
    readonly property color inkSoft: orbit ? "#49415E" : lighter(ink, 0.13)
    readonly property color inkFaint: "#685E79"
    // working surfaces
    readonly property color petrolHi: orbit ? "#443B58" : lighter(petrolLo, 0.14)
    readonly property color petrol: orbit ? "#2C253E" : lighter(petrolLo, 0.045)
    readonly property color petrolLo: finish.glass
    readonly property color petrolDeep: orbit ? "#161225" : darker(petrolLo, 0.36)
    readonly property color grid: "#1B4746"
    readonly property color gridBeat: "#2A5F5C"
    readonly property color gridBar: "#3C7A72"
    readonly property color screenInk: "#F6F1FF"
    readonly property color screenDim: orbit ? "#C3B9DC" : lighter(petrolLo, 0.77)
    readonly property color screenFaint: orbit ? "#A69ABD" : lighter(petrolLo, 0.65)
    // Illuminated readouts only (curves, display text, page titles on the dark screens; never buttons): studio = citron phosphor, classic = the pale ink above
    readonly property color lcd: studio ? finish.light : screenInk
    readonly property color lcdDim: studio ? lighter(lcd, 0.22) : screenDim
    readonly property color lcdFaint: screenFaint
    readonly property color screenGlow: finish.light
    // Citron marks a selected control. Coral marks the active pattern and the record path.
    readonly property color amber: finish.lamp
    readonly property color coral: "#FC897F"
    // hardware
    // Legacy editor switches retained for the engine and effects surfaces.
    readonly property string skin: "studio"
    readonly property bool studio: skin === "studio"
    // Pad spacing preset for the workspace layouts.
    readonly property string padStyle: "bakelite"
    readonly property color brass: "#DCC896"
    readonly property color brassHi: "#F2E7CE"
    readonly property color brassLo: "#B09A6C"
    readonly property color woodHi: "#A25E30"
    readonly property color wood: "#7E4522"
    readonly property color woodLo: "#5A2F15"
    readonly property color recRed: "#D4483A"
    readonly property color playGreen: "#1F5A4C"
    readonly property color modeHot: "#E5502E"
    // pastel accents (soft, never saturated RGB)
    readonly property var trackBase: [finish.note, "#C5A17D", "#C7B779", "#8DB49C", "#79AAA9", "#8EAABD", "#AC9BB8", "#BC98AA"]
    // sixteen tracks: page 2 (tracks 9–16) repeats the eight accents in order, so a page is always eight distinct colours
    readonly property var track: trackBase.concat(trackBase)
    readonly property var pattern: ["#5FB79A", "#2E7F6A", "#E3B94E", "#E4795C",
                                    "#4A9FA2", "#2D7563", "#D9A55B", "#E28560",
                                    "#4B9DA0", "#5DAF93", "#E58F78", "#E87E6A",
                                    "#4FA2A2", "#A6706C", "#EBA48A", "#E9806C"]
    // illumination colours for performance pads and note lamps: teal · mustard · coral · mauve · powder blue · seafoam · rose · butter
    readonly property var lamp: ["#62C4B0", "#EBBE50", "#EA7F68", "#C698D4", "#7FB4DC", "#8FD0A0", "#E79DB0", "#EDD27A"]
    // channel-strip / faceplate paint (bright period pastels, one per track slot)
    readonly property var strip: ["#E8A29F", "#EDB58A", "#EBD58A", "#A9D8B9", "#9FD0EC", "#92BFE6", "#C6A9DE", "#E8A2B8"]
    // chord-pad rows when lit: seafoam · cyan · plum · pink
    readonly property var chordRow: ["#6FD9AE", "#4DCBE6", "#B46FB8", "#F08FB8"]
    // Functional enamel inserts; dark measurement surfaces remain neutral.
    readonly property color phosphor: "#D9E9A5"
    readonly property color enamelCoral: "#E7A29A"
    readonly property color enamelSage: "#A9D4B2"
    readonly property color enamelBlue: "#9CC7E2"
    readonly property color enamelLilac: "#C7ABDC"
    readonly property color enamelOchre: "#EBD18A"
    // type
    readonly property string sans: "Nimbus Sans"
    readonly property string narrow: "Nimbus Sans Narrow"
    readonly property string mono: "DejaVu Sans Mono"

    // 16 drum lanes: a continuous sweep through the track palette
    function lane(i) {
        var p = track, x = Math.max(0, Math.min(7, i / 15 * 7)), a = Math.floor(x), b = Math.min(7, a + 1), f = x - a
        return mix(p[a], p[b], f)
    }
    function alpha(c, a) { var q = Qt.color(c); return Qt.rgba(q.r, q.g, q.b, a) }
    function mix(a, b, f) { var p = Qt.color(a), q = Qt.color(b); return Qt.rgba(p.r + (q.r - p.r) * f, p.g + (q.g - p.g) * f, p.b + (q.b - p.b) * f, 1) }
    function lighter(c, f) { return mix(c, "#ffffff", f) }
    function darker(c, f) { return mix(c, "#000000", f) }
}
