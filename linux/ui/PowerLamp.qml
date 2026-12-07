import QtQuick

// Module power indicator: a jewel lamp that glows bright teal when the module is on, goes dark when off. Click to toggle.
Item {
    id: p
    property bool on: true
    property real size: 22 * Theme.u
    signal clicked()
    width: size; height: size
    readonly property color glow: "#35E8DA"
    Halo { z: -1; width: p.width; height: p.height; visible: p.on; color: p.glow; cornerRadius: width / 2; spread: 22 * Theme.u; peak: 0.55 }
    Rectangle { anchors.fill: parent; radius: width / 2; color: "#031012"; border.color: Theme.brassLo; border.width: Math.max(1.2, Theme.u * 1.5) }
    Rectangle { anchors.centerIn: parent; width: parent.width - 6 * Theme.u; height: width; radius: width / 2
        gradient: Gradient { GradientStop { position: 0; color: p.on ? "#C9FFF6" : "#16403F" } GradientStop { position: 1; color: p.on ? "#35E8DA" : "#0A2A2B" } } }
    MouseArea { anchors.fill: parent; anchors.margins: -4 * Theme.u; cursorShape: Qt.PointingHandCursor; onClicked: p.clicked() }
}
