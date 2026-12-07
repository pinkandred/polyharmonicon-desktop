import QtQuick

// A note event: one rectangular lamp behind smoked glass. The whole rectangle IS the note — its width is the duration. No head, no tail, no direction.
// Layers: bloom cast into the glass · darker lamp frame · diffused luminous body (brighter in the middle) · phosphor grain · glass sheen.
Item {
    id: trace
    property color ink: Theme.phosphor
    property bool selected: false
    property real velocity: 0.7
    property bool automatic: false
    readonly property real lamp: 0.80 + 0.20 * Math.max(0, Math.min(1, velocity))   // harder notes burn brighter
    readonly property real r: Math.min(2.6 * Theme.u, Math.min(width, height) * 0.22)
    readonly property real inset: Math.max(1, Math.min(2.2 * Theme.u, height * 0.12))

    // light spilling into the surrounding smoked glass
    Repeater {
        model: [{ g: 11, a: 0.06 }, { g: 7, a: 0.09 }, { g: 4, a: 0.14 }, { g: 1.8, a: 0.22 }]
        Rectangle { x: -modelData.g * Theme.u; y: -modelData.g * Theme.u; width: trace.width + 2 * modelData.g * Theme.u; height: trace.height + 2 * modelData.g * Theme.u
            radius: trace.r + modelData.g * Theme.u * 0.8; color: Theme.alpha(trace.ink, modelData.a * trace.lamp * (trace.automatic ? 0.7 : 1)) }
    }
    // lamp frame: the slightly darker perimeter
    Rectangle { anchors.fill: parent; radius: trace.r
        color: Theme.mix(trace.ink, "#06191A", 0.30); opacity: 0.96
        border.color: trace.selected ? Theme.creamHi : Theme.mix(trace.ink, "#06191A", 0.62); border.width: trace.selected ? Math.max(1.4, Theme.u * 1.6) : Theme.u * 0.8 }
    // diffused body
    Rectangle {
        id: body
        x: trace.inset; y: trace.inset; width: Math.max(1, parent.width - 2 * trace.inset); height: Math.max(1, parent.height - 2 * trace.inset)
        radius: Math.max(1, trace.r - trace.inset * 0.5)
        opacity: trace.lamp * (trace.automatic ? 0.78 : 1)
        gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: Theme.lighter(trace.ink, 0.22) }
            GradientStop { position: 0.45; color: Theme.lighter(trace.ink, 0.50) }
            GradientStop { position: 1; color: Theme.mix(trace.ink, "#06191A", 0.08) } }
        // light pools toward the middle of the window and falls off toward each end
        Rectangle { anchors.fill: parent; radius: parent.radius
            gradient: Gradient { orientation: Gradient.Horizontal
                GradientStop { position: 0; color: "#38061A1A" }
                GradientStop { position: 0.30; color: "#00061A1A" }
                GradientStop { position: 0.68; color: "#0CFFFFFF" }
                GradientStop { position: 1; color: "#2E061A1A" } } }
        // phosphor grain
        Image { anchors.fill: parent; source: "assets/physical/phosphor-grain.png"; fillMode: Image.Tile; opacity: 0.11; smooth: false }
        // glass sheen along the upper edge
        Rectangle { x: parent.radius * 0.6; y: Theme.u * 0.6; width: parent.width - parent.radius * 1.2; height: Math.max(1, parent.height * 0.20); radius: height / 2
            color: "#20FFFFFF" }
    }
}
