import QtQuick

// Playhead: a slim warm line that glides across the step (interpolated over one step), with a soft wake.
Item {
    id: p
    property int col: -1              // current local column (−1 = stopped / off-page)
    property real cellW: 20
    property real stepMs: 117
    property bool running: false
    property color tint: "#F0A05A"
    visible: col >= 0
    width: Math.max(2, Theme.u * 2); height: parent ? parent.height : 0
    x: target
    property real target: col * cellW
    Behavior on x { enabled: p.running && p.animate; NumberAnimation { duration: p.stepMs; easing.type: Easing.Linear } }
    property bool animate: true
    property int lastCol: -1
    onColChanged: { animate = col > lastCol; lastCol = col }
    Rectangle { anchors.fill: parent; radius: width / 2
        gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: Qt.rgba(1.0, 0.72, 0.36, 0.95) } GradientStop { position: 1; color: Qt.rgba(0.95, 0.55, 0.30, 0.85) } } }
    Rectangle { x: -p.cellW * 0.9; width: p.cellW * 0.9; height: parent.height; opacity: 0.35
        gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#00F0A05A" } GradientStop { position: 1; color: "#66F0A05A" } } }
    Rectangle { x: -Theme.u * 3; y: -Theme.u * 2; width: Theme.u * 8; height: Theme.u * 5; radius: Theme.u * 1.5; color: "#F0B060" }   // head marker
}
