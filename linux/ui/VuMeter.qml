import QtQuick

// Post-tape levels from the existing meter channel drive a damped mechanical movement.
Item {
    id: v
    property real level: 0
    property string caption: "LEFT"
    property real needle: 0
    property real needleVelocity: 0
    // Visual calibration only: 0 VU at -18 dBFS, with the printed +3 at the right stop.
    readonly property real db: level > 0.00001 ? 20 * Math.log(level) / Math.LN10 + 18 : -60
    readonly property real target: db <= -20 ? 0 : Math.min(1, Math.pow(Math.max(0, (db + 20) / 23), 1.55))
    function scalePosition(dbValue) { return Math.pow((dbValue + 20) / 23, 1.55) }
    FrameAnimation {
        running: v.visible && (Math.abs(v.target - v.needle) > 0.0001 || Math.abs(v.needleVelocity) > 0.0001)
        onTriggered: {
            // Substeps make the spring independent of refresh rate and survive a slow frame.
            var dt = Math.min(frameTime, 0.05), steps = Math.max(1, Math.ceil(dt / 0.008)), h = dt / steps
            for (var i = 0; i < steps; i++) {
                v.needleVelocity += (225 * (v.target - v.needle) - 25 * v.needleVelocity) * h
                v.needle += v.needleVelocity * h
                if (v.needle < 0 || v.needle > 1) { v.needle = Math.max(0, Math.min(1, v.needle)); v.needleVelocity = 0 }
            }
            if (Math.abs(v.target - v.needle) < 0.0001 && Math.abs(v.needleVelocity) < 0.0001) { v.needle = v.target; v.needleVelocity = 0 }
        }
    }



    readonly property var markDb: [-20, -10, -3, 0, 3]
    readonly property var markAngle: [-42.4, -18.8, -1.0, 9.7, 42.0]
    function angleOf(n) {                       // needle position 0…1 (the existing damped value) → degrees on the printed scale
        var d = -20 + 23 * Math.pow(Math.max(0, Math.min(1, n)), 1 / 1.55)
        for (var i = 1; i < markDb.length; i++)
            if (d <= markDb[i]) return markAngle[i - 1] + (markAngle[i] - markAngle[i - 1]) * (d - markDb[i - 1]) / (markDb[i] - markDb[i - 1])
        return markAngle[markAngle.length - 1]
    }
    readonly property real s: Math.min(width/238, height/215)
    readonly property real ox: (width - 238*s)/2
    readonly property real oy: (height - 215*s)/2
    Rectangle {
        x: v.ox+12*v.s; y: v.oy+16*v.s; width: 214*v.s; height: 158*v.s; radius: 12*v.s
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.shell }
            GradientStop { position: 0.12; color: Theme.keyFace }
            GradientStop { position: 1; color: Theme.lighter(Theme.shell,0.55) }
        }
        Text { anchors.horizontalCenter: parent.horizontalCenter; y: 104*v.s; text: "VU"
            font.family: Theme.sans; font.bold: true; font.pixelSize: 23*v.s; color: Theme.ink }
        Canvas {
            anchors.fill: parent
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                var g = getContext("2d")
                g.reset()
                g.scale(v.s,v.s)
                g.translate(109,177)
                var rad = Math.PI/180
                for (var i=0; i<4; i++) {
                    var start = v.markAngle[i]*rad, end = v.markAngle[i+1]*rad
                    g.strokeStyle = i===3 ? "#BE365B" : "#292137"
                    g.lineWidth = 3
                    g.beginPath()
                    g.arc(0,0,100,start-Math.PI/2,end-Math.PI/2)
                    g.stroke()
                    for (var j=0; j<=4; j++) {
                        g.save()
                        g.rotate(start+(end-start)*j/4)
                        g.beginPath()
                        g.moveTo(0,-100)
                        g.lineTo(0,j%4===0 ? -114 : -107)
                        g.stroke()
                        g.restore()
                    }
                }
            }
        }
        Repeater {
            model: v.markDb
            Text {
                readonly property real a: v.markAngle[index]*Math.PI/180
                x: (109+124*Math.sin(a))*v.s-width/2; y: (177-124*Math.cos(a))*v.s-height/2
                text: modelData>0 ? "+"+modelData : modelData
                color: index>=3 ? "#BB254B" : Theme.ink
                font.family: Theme.sans; font.bold: true; font.pixelSize: Math.max(6,16*v.s)
            }
        }
    }
    Item {
        id: windowClip
        objectName: "vuWindow"
        x: v.ox + 18.5 * v.s; y: v.oy + 23.75 * v.s; width: 201 * v.s; height: 147.25 * v.s; clip: true
        // needle: its own pivot item, so the pivot is exact whatever the size
        Item {
            id: pivot
            objectName: "vuPivot"
            x: (121 - 18.5) * v.s; y: (193 - 23.75) * v.s
            rotation: v.angleOf(v.needle)
            Rectangle { x: v.s * 0.9; y: -v.s * 106; width: Math.max(1, v.s * 1.1); height: v.s * 106; color: "#44341D"; opacity: 0.28 }
            Rectangle { x: -width / 2; y: -v.s * 108; width: Math.max(0.9, v.s * 2.4); height: v.s * 108; color: "#CC255A" }
        }
        // glass belongs to the housing, not the needle
        Rectangle { anchors.fill: parent
            gradient: Gradient { GradientStop { position: 0; color: "#22FFFFE3" } GradientStop { position: 0.35; color: "#00FFFFE3" } GradientStop { position: 1; color: "#0C0F1B13" } } }
    }
    Text { x: v.ox; width: 238*v.s; y: v.oy + 186 * v.s; horizontalAlignment: Text.AlignHCenter
        text: v.caption; color: "#E8E1F6"; font.family: Theme.narrow; font.bold: true; font.pixelSize: Math.max(6, 17 * v.s); font.letterSpacing: Theme.u }
}
