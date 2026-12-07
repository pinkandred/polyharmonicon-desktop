pragma Singleton
import QtQuick

// The panel's palette (same values as the iPad app's `PH` theme).
QtObject {
    readonly property color petrol: "#28656A"
    readonly property color chartreuse: "#9BA35F"
    readonly property color pink: "#C78080"
    readonly property color screenInk: "#EBECDD"
    readonly property color screenDim: "#B8C6BE"
    readonly property color screenLine: "#839A90"
    readonly property color screenPanel: "#183B3C"
    readonly property color screen: "#0D2C2E"
    readonly property color shell: "#194D52"
    readonly property color chassisTop: "#E1D2B7"
    readonly property color chassisMid: "#D9C7A9"
    readonly property color chassisLow: "#123B3E"
    readonly property color well: "#CAC3B1"
    readonly property color cell: "#E2D6BD"
    readonly property color surface: "#E2D6BD"
    readonly property color surfaceHi: "#F4EDD9"
    readonly property color border: "#393832"
    readonly property color ink: "#242622"
    readonly property color label: "#3E4139"
    readonly property color labelDim: "#484A41"
    readonly property color accent: "#C78080"
    readonly property color warning: "#C78080"
    readonly property string mono: "DejaVu Sans Mono"
    function alpha(c, a) { return Qt.rgba(Qt.color(c).r, Qt.color(c).g, Qt.color(c).b, a) }
}
