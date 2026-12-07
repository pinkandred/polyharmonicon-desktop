import QtQuick

// A sample's waveform with its play region highlighted and a playhead. Click/drag = move the playhead (granular position).
Item {
    id: sw
    property var wave: []
    property var trim: [0, 1]
    property real pos: 0
    property var loop: [0, 0, 0, 0]       // [mode 0 off · 1 fwd · 2 ping-pong, start, end, crossfade] as fractions of the whole buffer
    property color tint: Theme.track[4]
    property color region: Theme.track[1]
    property bool interactive: true
    signal scrub(real f)
    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u }
    Canvas {
        id: cv
        anchors.fill: parent
        property var w: sw.wave
        property var tr: sw.trim
        property var lp: sw.loop
        onLpChanged: requestPaint()
        onWChanged: requestPaint(); onTrChanged: requestPaint(); onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
        onPaint: {
            var g = getContext("2d"); g.reset()
            var W = width, H = height, mid = H / 2
            
            if (!w || !w.length) { g.fillStyle = Qt.rgba(1, 1, 1, 0.25); g.font = Math.round(12 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "center"; g.fillText("no sample", W / 2, mid); return }
            var t0 = tr[0] * W, t1 = tr[1] * W
            g.fillStyle = Qt.rgba(Qt.color(sw.region).r, Qt.color(sw.region).g, Qt.color(sw.region).b, 0.20); g.fillRect(t0, 0, Math.max(1, t1 - t0), H)
            var n = w.length, bw = W / n
            for (var i = 0; i < n; i++) {
                var x = i * bw, amp = Math.max(0.01, w[i]) * (H * 0.46)
                var inside = x >= t0 && x <= t1
                g.fillStyle = inside ? Qt.color(sw.region) : Qt.color(sw.tint)
                g.globalAlpha = inside ? 0.95 : 0.55
                g.fillRect(x, mid - amp, Math.max(1, bw - 0.6), amp * 2)
            }
            g.globalAlpha = 1
            if (lp && lp[0] > 0 && lp[2] > lp[1]) {                       // loop region: a cool band, its cross-fade as a ramp into the loop end
                var l0 = lp[1] * W, l1 = lp[2] * W
                g.fillStyle = "rgba(110,190,230,0.16)"; g.fillRect(l0, 0, l1 - l0, H)
                if (lp[0] === 1 && lp[3] > 0) { var xf = lp[3] * W; g.fillStyle = "rgba(110,190,230,0.30)"; g.fillRect(Math.max(l0, l1 - xf), 0, Math.min(xf, l1 - l0), H) }
                g.strokeStyle = "rgba(130,205,240,0.95)"; g.lineWidth = 1.5; g.beginPath(); g.moveTo(l0 + 0.5, 0); g.lineTo(l0 + 0.5, H); g.moveTo(l1 - 0.5, 0); g.lineTo(l1 - 0.5, H); g.stroke()
                g.fillStyle = "rgba(130,205,240,0.95)"; g.font = Math.round(10 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "left"; g.fillText(lp[0] === 1 ? "LOOP" : "PING-PONG", l0 + 4, 12 * Theme.u)
            }
            g.strokeStyle = Qt.rgba(1, 0.9, 0.7, 0.9); g.lineWidth = 1.5
            g.beginPath(); g.moveTo(t0 + 0.5, 0); g.lineTo(t0 + 0.5, H); g.moveTo(t1 - 0.5, 0); g.lineTo(t1 - 0.5, H); g.stroke()
        }
    }
    Rectangle { visible: sw.wave.length > 0; x: sw.pos * sw.width - 1; width: 2; height: parent.height; color: "#FFE2A8"
        Rectangle { x: -3; width: 8; height: 6; radius: 2; color: "#FFE2A8" } }
    MouseArea { anchors.fill: parent; enabled: sw.interactive
        onPressed: (m) => sw.scrub(Math.max(0, Math.min(1, m.x / width)))
        onPositionChanged: (m) => { if (pressed) sw.scrub(Math.max(0, Math.min(1, m.x / width))) } }
}
