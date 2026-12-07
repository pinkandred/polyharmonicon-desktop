import QtQuick
import QtQuick.Effects

// Visual cap only. The original KeyButton owns the hit area, signals and mounted glyph.
Item {
    id: cap
    property color capColor: "#E4CFA0"
    property bool hovered: false
    property bool depressed: false
    readonly property bool software: GraphicsInfo.api === GraphicsInfo.Software
    BorderImage {
        id: material; anchors.fill: parent; visible: cap.software
        source: "assets/physical/key-blank-cream-s.png"          // the supplied cream key with its brass bezel, sliced so any size keeps the bezel crisp
        border { left: 13; right: 13; top: 13; bottom: 14 }
    }
    MultiEffect {
        anchors.fill: material; source: material; visible: !cap.software
        colorization: 0.88; colorizationColor: cap.capColor
        brightness: 0.065 + (cap.hovered && !cap.depressed ? 0.035 : 0)
        contrast: 0.10
    }
    Rectangle { visible: cap.software; anchors.fill: parent; anchors.margins: Theme.u; radius: 3 * Theme.u; opacity: 0.76
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.lighter(cap.capColor, cap.hovered ? 0.12 : 0.07) }
            GradientStop { position: 0.88; color: cap.capColor }
            GradientStop { position: 1; color: Theme.darker(cap.capColor, 0.3) }
        }
    }
    Rectangle { anchors.fill: parent; anchors.margins: 0.8 * Theme.u; radius: 3 * Theme.u
        color: "transparent"; border.color: Theme.alpha("#FFF5D7", cap.depressed ? 0.12 : 0.22); border.width: 0.65 * Theme.u }
    Rectangle { x: 3 * Theme.u; y: parent.height - height - Theme.u; width: parent.width - 6 * Theme.u
        height: (cap.depressed ? 1 : 2.5) * Theme.u; radius: Theme.u; color: Theme.alpha("#3B2716", 0.30) }
}
