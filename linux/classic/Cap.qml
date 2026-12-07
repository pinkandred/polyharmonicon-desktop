import QtQuick

// A hardware key: cream cap, flat ink outline, lit in its colour when active.
Item {
    id: cap
    property string label: ""
    property string legend: ""
    property color tint: Theme.pink
    property bool active: false
    property real u: 8
    property real radius: u
    property int fontWeight: Font.Bold
    property real fontSize: Math.max(6, u * 1.0)
    property bool muted: false
    signal pressed()
    signal released()

    Rectangle {
        id: face
        anchors.fill: parent
        anchors.bottomMargin: down ? 0 : u * 0.22
        y: down ? u * 0.15 : 0
        radius: cap.radius
        color: cap.active ? Theme.alpha(cap.tint, 0.84) : Theme.surface
        border.color: Theme.alpha(Theme.border, cap.active ? 1 : 0.5)
        border.width: cap.active ? 1.6 : 1
        property bool down: ma.pressed
        gradient: cap.active ? null : null
        Rectangle {   // top highlight
            anchors.fill: parent; radius: parent.radius; visible: cap.active
            gradient: Gradient {
                GradientStop { position: 0; color: "#20FFFFFF" }
                GradientStop { position: 1; color: "#00FFFFFF" }
            }
        }
        Column {
            anchors.centerIn: parent
            spacing: 0
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: cap.label
                color: Theme.ink
                font.family: Theme.mono; font.pixelSize: cap.fontSize; font.weight: cap.fontWeight
                elide: Text.ElideRight
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: cap.legend.length > 0
                text: cap.legend
                color: Theme.labelDim
                font.family: Theme.mono; font.pixelSize: Math.max(4, cap.u * 0.62)
            }
        }
    }
    // key shadow
    Rectangle {
        z: -1; anchors.fill: parent; anchors.topMargin: u * 0.22; radius: cap.radius
        color: "#66000000"; visible: !face.down
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        onPressed: cap.pressed()
        onReleased: cap.released()
        onCanceled: cap.released()
    }
}
