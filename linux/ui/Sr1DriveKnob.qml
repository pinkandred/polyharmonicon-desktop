import QtQuick


// SR-1 record level. The index turns against the fixed calibration ring.

Item {
    id: k
    property real value: 0
    property real defaultValue: 0.4
    property real dial: 72 * Theme.u              // diameter of the knob body
    signal moved(real v)
    readonly property real span: dial * 1.8      // body + calibration ring
    implicitWidth: span; implicitHeight: span
    readonly property real angle: (Math.max(0, Math.min(1, value)) - 0.5) * 270

    Canvas {
        anchors.fill: parent
        property color markings: Theme.panelPrint
        onMarkingsChanged: requestPaint()
        onWidthChanged: requestPaint()
        onPaint: {
            var g = getContext("2d"); g.reset()
            var c = width / 2, r0 = k.dial * 0.555, rMaj = r0 + k.dial * 0.115, rMin = r0 + k.dial * 0.065, rNum = r0 + k.dial * 0.255
            g.strokeStyle = Theme.panelPrint; g.fillStyle = Theme.panelPrint
            g.font = "bold " + Math.round(8.5 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "center"; g.textBaseline = "middle"
            for (var i = 0; i <= 20; i++) {
                var a = (-135 + i * 13.5) * Math.PI / 180, s = Math.sin(a), co = -Math.cos(a), major = i % 2 === 0
                g.lineWidth = major ? Math.max(1.3, Theme.u * 1.5) : Math.max(0.8, Theme.u * 0.8)
                g.beginPath(); g.moveTo(c + s * r0, c + co * r0); g.lineTo(c + s * (major ? rMaj : rMin), c + co * (major ? rMaj : rMin)); g.stroke()
                if (i % 4 === 0) g.fillText(String(i / 2), c + s * rNum, c + co * rNum)
            }
        }
    }

    Rectangle { x: (k.span - k.dial) / 2 + Theme.u * 1.5; y: (k.span - k.dial) / 2 + Theme.u * 3; width: k.dial; height: width; radius: width / 2; color: "#40000000" }
    Rectangle {
        id: body
        objectName: "sr1KnobBody"; width: k.dial; height: width; radius: width/2
        x: (k.span-k.dial)/2; y: x; color: Theme.ink
        rotation: k.angle
        Behavior on rotation { enabled: !ma.pressed; NumberAnimation { duration: 45 } }
        Repeater { model: 36
            Item { anchors.fill: parent; rotation: index*10
                Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: Theme.u; width: 2*Theme.u; height: 4*Theme.u; color: "#726880" }
            }
        }
        Rectangle { anchors.fill: parent; anchors.margins: 5*Theme.u; radius: width/2; color: Theme.darkKey; border.color: "#746A82" }
        Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 3*Theme.u; width: 3*Theme.u; height: k.dial*0.33; color: Theme.amber }
    }
    MouseArea {
        id: ma
        anchors.fill: parent; preventStealing: true
        property real startY: 0; property real startV: 0
        onPressed: (m) => { startY = m.y; startV = k.value }
        onPositionChanged: (m) => {
            if (!pressed) return
            var fine = (m.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) ? 0.15 : 1.0
            k.moved(Math.max(0, Math.min(1, startV + (startY - m.y) / (150 * Theme.u) * fine)))
        }
        onDoubleClicked: k.moved(k.defaultValue)
        onWheel: (w) => k.moved(Math.max(0, Math.min(1, k.value + (w.angleDelta.y > 0 ? 0.01 : -0.01))))
    }
}
