import QtQuick

// One pad of the performance well: paper face, colour lit by `level`, printed legend.
Item {
    id: pad
    property string label: ""
    property string sub: ""
    property color tint: Theme.pink
    property real level: 0
    property bool emph: false
    property bool dim: false
    property bool root: false
    property real u: 8
    property bool held: false
    signal pressed()
    signal released()
    property bool down: ma.pressed || held

    Rectangle {
        anchors.fill: parent
        anchors.topMargin: pad.down ? u * 0.15 : 0
        anchors.bottomMargin: pad.down ? 0 : u * 0.2
        radius: u * 0.9
        color: Theme.surface
        border.color: Theme.alpha(Theme.border, pad.emph || pad.down ? 0.95 : 0.4)
        border.width: pad.emph || pad.down ? 2.2 : 1
        Rectangle { anchors.fill: parent; radius: parent.radius; color: pad.tint; opacity: pad.down ? Math.max(0.72, pad.level) : pad.level }
        Column {
            anchors.centerIn: parent
            Rectangle { visible: pad.root && pad.label === ""; width: u * 0.85; height: u * 0.85; radius: width / 2; color: Theme.ink; anchors.horizontalCenter: parent.horizontalCenter }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: pad.label
                visible: pad.label !== "" && pad.label !== "FX · FILL"
                color: Theme.ink; font.family: Theme.mono; font.bold: true
                font.pixelSize: Math.max(6, u * 0.95)
                width: Math.min(implicitWidth, pad.width - 4); elide: Text.ElideRight
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: pad.sub !== "" && pad.sub !== "root" ? "→ " + pad.sub : ""
                visible: text !== ""
                color: Theme.alpha(Theme.ink, 0.55); font.family: Theme.mono; font.pixelSize: Math.max(4, u * 0.5)
            }
        }
        Text {
            visible: pad.label === "FX · FILL"
            anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: u * 0.5
            text: "FX · FILL"; color: pad.level > 0 ? Theme.alpha(Theme.ink, 0.75) : Theme.labelDim
            font.family: Theme.mono; font.pixelSize: Math.max(4, u * 0.55)
        }
    }
    Rectangle { z: -1; anchors.fill: parent; anchors.topMargin: u * 0.2; radius: u * 0.9; color: "#55000000"; visible: !pad.down }
    MouseArea { id: ma; anchors.fill: parent; onPressed: pad.pressed(); onReleased: pad.released(); onCanceled: pad.released() }
}
