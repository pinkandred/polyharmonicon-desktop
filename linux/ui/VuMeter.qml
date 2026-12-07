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
    // ---- the supplied meter face (bezel, lit card, scale; no needle baked in) ----
    // Artwork coordinates (assets/physical/vu-face.png is 238×215): window x 18.5…219.5, y 23.75…171; needle pivot (121, 193); the scale
    // spans −42.4° (−20) … +42° (+3). Marks on the printed scale: −20 −42.4° · −10 −18.8° · −3 −1° · 0 +9.7° · +3 +42°.
    readonly property var markDb: [-20, -10, -3, 0, 3]
    readonly property var markAngle: [-42.4, -18.8, -1.0, 9.7, 42.0]
    function angleOf(n) {                       // needle position 0…1 (the existing damped value) → degrees on the printed scale
        var d = -20 + 23 * Math.pow(Math.max(0, Math.min(1, n)), 1 / 1.55)
        for (var i = 1; i < markDb.length; i++)
            if (d <= markDb[i]) return markAngle[i - 1] + (markAngle[i] - markAngle[i - 1]) * (d - markDb[i - 1]) / (markDb[i] - markDb[i - 1])
        return markAngle[markAngle.length - 1]
    }
    Image { id: faceImg; anchors.fill: parent; source: "assets/physical/vu-face.png"; fillMode: Image.PreserveAspectFit; mipmap: true; smooth: true }
    readonly property real s: faceImg.paintedWidth / 238
    readonly property real ox: (width - faceImg.paintedWidth) / 2
    readonly property real oy: (height - faceImg.paintedHeight) / 2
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
            Rectangle { x: -width / 2; y: -v.s * 108; width: Math.max(0.9, v.s * 1.15); height: v.s * 108; color: "#1E241B" }
        }
        // glass belongs to the housing, not the needle
        Rectangle { anchors.fill: parent
            gradient: Gradient { GradientStop { position: 0; color: "#22FFFFE3" } GradientStop { position: 0.35; color: "#00FFFFE3" } GradientStop { position: 1; color: "#0C0F1B13" } } }
    }
    Text { x: v.ox; width: faceImg.paintedWidth; y: v.oy + 186 * v.s; horizontalAlignment: Text.AlignHCenter
        text: v.caption; color: "#E6D1A1"; font.family: Theme.narrow; font.bold: true; font.pixelSize: Math.max(6, 17 * v.s); font.letterSpacing: Theme.u }
}
