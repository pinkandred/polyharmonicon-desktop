import QtQuick

// Illuminated display text: the Text plus a soft halo of its own colour made from offset copies (studio skin only; classic draws plain text).
Item {
    id: g
    property alias text: t.text
    property alias font: t.font
    property color color: Theme.screenInk
    property color glowColor: Theme.screenGlow
    property real glow: 1                  // 0 = off
    implicitWidth: t.implicitWidth; implicitHeight: t.implicitHeight
    Repeater {
        model: Theme.studio && g.glow > 0 ? [[2, 0, 0.16], [-2, 0, 0.16], [0, 2, 0.16], [0, -2, 0.16], [1.5, 1.5, 0.16], [-1.5, -1.5, 0.16], [1.5, -1.5, 0.16], [-1.5, 1.5, 0.16],
                                              [3.5, 0, 0.07], [-3.5, 0, 0.07], [0, 3.5, 0.07], [0, -3.5, 0.07]] : []
        Text { x: modelData[0] * Theme.u; y: modelData[1] * Theme.u; text: t.text; font: t.font; color: Theme.alpha(g.glowColor, modelData[2] * g.glow) }
    }
    Text { id: t; color: g.color }
}
