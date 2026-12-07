import QtQuick

// Rotary encoder face (value 0…100 sweeps -140°…+140°). Vertical drag turns it.
Item {
    id: dial
    property real value: 0                 // 0…100
    property color tint: Theme.petrol
    property bool armed: false
    property bool modulated: false
    property real u: 8
    signal moved(real v)
    signal reset()
    signal longPressed()
    readonly property real frac: Math.max(0, Math.min(1, value / 100))

    Rectangle {   // cast shadow / underside
        width: parent.width * 0.745; height: width; radius: width / 2; color: "#161D1B"
        anchors.centerIn: parent; anchors.verticalCenterOffset: parent.height * 0.035
    }
    Rectangle {   // machined rim
        width: parent.width * 0.75; height: width; radius: width / 2; anchors.centerIn: parent
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#F3EEDC" }
            GradientStop { position: 0.35; color: "#9F9E8F" }
            GradientStop { position: 0.76; color: "#30372F" }
            GradientStop { position: 1; color: "#131B17" }
        }
    }
    Rectangle {   // coloured cap
        id: cap
        width: parent.width * 0.68; height: width; radius: width / 2; anchors.centerIn: parent
        color: dial.tint
        border.color: "#70000000"; border.width: Math.max(1, parent.width * 0.018)
        Rectangle { anchors.fill: parent; radius: width / 2
            gradient: Gradient {
                GradientStop { position: 0; color: "#42FFFFFF" }
                GradientStop { position: 0.35; color: "#10FFFFFF" }
                GradientStop { position: 1; color: "#64000000" }
            }
        }
        Item {
            anchors.fill: parent
            rotation: -140 + dial.frac * 280
            Rectangle {
                width: Math.max(1.6, dial.width * 0.026); height: dial.width * 0.25; radius: width / 2
                color: Theme.surfaceHi
                x: parent.width / 2 - width / 2; y: parent.height / 2 - dial.width * 0.17 - height / 2
            }
        }
    }
    Repeater {    // engraved calibration dots
        model: 19
        Rectangle {
            width: Math.max(1, dial.width * 0.017); height: width; radius: width / 2; color: Theme.ink
            x: dial.width / 2 - width / 2 + Math.sin((-140 + index * 280 / 18) * Math.PI / 180) * dial.width * 0.46
            y: dial.height / 2 - height / 2 - Math.cos((-140 + index * 280 / 18) * Math.PI / 180) * dial.width * 0.46
        }
    }
    Rectangle {   // modulation ring
        visible: dial.modulated
        anchors.fill: parent; anchors.margins: -3; radius: width / 2; color: "transparent"
        border.color: Theme.alpha(dial.tint, 0.7); border.width: 1.2
    }
    SequentialAnimation on opacity {   // armed encoders breathe
        running: dial.armed; loops: Animation.Infinite
        NumberAnimation { to: 0.55; duration: 450 }
        NumberAnimation { to: 1; duration: 450 }
    }

    MouseArea {
        anchors.fill: parent
        property real startY: 0
        property real startV: 0
        property bool dragged: false
        property double lastTap: 0
        // Double-tap = reset to default. Detected here (two quick taps without dragging) rather than via
        // the platform's double-click event, which not every compositor/backend delivers.
        onPressed: (m) => { startY = m.y; startV = dial.value; dragged = false; hold.restart()
            var now = Date.now()
            if (now - lastTap < 400 && lastTap > 0) { lastTap = 0; hold.stop(); dial.reset() } }
        onPositionChanged: (m) => {
            if (!pressed) return
            if (Math.abs(m.y - startY) > 3) { dragged = true; hold.stop() }
            if (dragged) dial.moved(Math.max(0, Math.min(100, startV + (startY - m.y) * 0.35)))
        }
        onReleased: { hold.stop(); if (!dragged) lastTap = Date.now(); else lastTap = 0 }
        onWheel: (w) => dial.moved(Math.max(0, Math.min(100, dial.value + (w.angleDelta.y > 0 ? 2 : -2))))
        Timer { id: hold; interval: 450; onTriggered: dial.longPressed() }
    }
}
