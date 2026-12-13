pragma Singleton
import QtQuick

// Design tokens for the desktop faceplate: pristine late-60s equipment — cream faceplate, petrol working
// surfaces, restrained wood and brass, soft pastel accents.
QtObject {
    property real designW: 1672              // window width in design units (layout decisions)
    property real u: 1                       // px per design unit; bound by Main.qml
    // faceplate
    readonly property color creamHi: "#F2E7CE"
    readonly property color cream: "#DED1B6"
    readonly property color creamLo: "#CABC9F"
    readonly property color creamEdge: "#948366"
    readonly property color creamShade: "#B9A57C"
    readonly property color ink: "#26261F"
    readonly property color inkSoft: "#4A4636"
    readonly property color inkFaint: "#7A705A"
    // working surfaces
    readonly property color petrolHi: "#1C4137"
    readonly property color petrol: "#14332E"
    readonly property color petrolLo: "#0A241F"
    readonly property color petrolDeep: "#061A16"
    readonly property color grid: "#1B4746"
    readonly property color gridBeat: "#2A5F5C"
    readonly property color gridBar: "#3C7A72"
    readonly property color screenInk: "#DCE8D8"
    readonly property color screenDim: "#8FB0A6"
    readonly property color screenFaint: "#5C8079"
    // Illuminated readouts only (curves, display text, page titles on the dark screens; never buttons): studio = green phosphor, classic = the pale ink above
    readonly property color lcd: studio ? "#A9F3BC" : screenInk
    readonly property color lcdDim: studio ? "#86C9A3" : screenDim
    readonly property color lcdFaint: studio ? "#75A78F" : screenFaint
    readonly property color screenGlow: "#91E5AA"
    // Amber marks a selected control. Coral marks the active pattern and the record path.
    readonly property color amber: "#F6BC58"
    readonly property color coral: "#EC7958"
    // hardware
    // Skin: "studio" = generated walnut / enamel plate / brass-bezel keys (assets/skin); "classic" = the previous procedural + photo look.
    // One switch, nothing else changes: set to "classic" to revert every skinned element at once.
    readonly property string skin: "studio"
    readonly property bool studio: skin === "studio"
    // performance pads under the studio skin: "rubber" | "bakelite" | "glass" | "classic" (the moulded cream cap)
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
    readonly property var trackBase: ["#C58E80", "#C5A17D", "#C7B779", "#8DB49C", "#79AAA9", "#8EAABD", "#AC9BB8", "#BC98AA"]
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
