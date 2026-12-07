import QtQuick

// The twelve pitch classes around the circle of fifths. Scale tones are lit, the key note is ivory; click a note to make it the key.
Canvas {
    id: w
    objectName: "scaleWheel"
    property int root: 0
    property var tones: []           // pitch classes (0…11, C = 0) in the scale
    property var keyNames: []
    signal pickRoot(int pc)
    property var hoverPc: -1
    onRootChanged: requestPaint(); onTonesChanged: requestPaint(); onHoverPcChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    readonly property var fifths: [0, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10, 5]
    function geom() { var c = Math.min(width, height); return { cx: width / 2, cy: height / 2, R: c * 0.47, r: c * 0.26 } }
    onPaint: {
        var g = getContext("2d"); g.reset()
        var m = geom(), cx = m.cx, cy = m.cy
        // Machined retaining rings sit outside the independently coloured sectors.
        g.beginPath(); g.arc(cx, cy, m.R + 2 * Theme.u, 0, Math.PI * 2)
        g.strokeStyle = "#020E10"; g.lineWidth = 3 * Theme.u; g.stroke()
        g.strokeStyle = "#536961"; g.lineWidth = Theme.u; g.stroke()
        for (var i = 0; i < 12; i++) {
            var pc = fifths[i], a0 = (i - 0.5) / 12 * 2 * Math.PI - Math.PI / 2, a1 = (i + 0.5) / 12 * 2 * Math.PI - Math.PI / 2
            var inScale = tones.indexOf(pc) >= 0, isRoot = pc === root
            g.beginPath(); g.arc(cx, cy, m.R, a0 + 0.012, a1 - 0.012); g.arc(cx, cy, m.r, a1 - 0.03, a0 + 0.03, true); g.closePath()
            // All twelve enamel sectors remain visible; harmonic membership changes brightness.
            g.fillStyle = isRoot ? "#E9CF83" : (inScale ? Theme.lighter(Theme.strip[(i + 3) % 8], 0.14) : Theme.mix(Theme.strip[(i + 3) % 8], Theme.petrol, 0.28))
            if (hoverPc === pc && !isRoot) g.fillStyle = Theme.mix(g.fillStyle, "#ffffff", 0.12)
            var material = g.fillStyle
            var enamel = g.createLinearGradient(0, cy - m.R, 0, cy + m.R)
            enamel.addColorStop(0, Theme.lighter(material, 0.09)); enamel.addColorStop(1, Theme.darker(material, 0.12))
            g.fillStyle = enamel; g.fill()
            g.strokeStyle = inScale ? Qt.rgba(1, 1, 1, 0.25) : "rgba(90,150,140,0.20)"; g.lineWidth = 1; g.stroke()
            var am = (a0 + a1) / 2, rr = (m.R + m.r) / 2
            g.fillStyle = "#1B2928"
            g.font = (isRoot ? "bold " : "") + Math.round(15 * Theme.u) + "px '" + Theme.sans + "'"; g.textAlign = "center"; g.textBaseline = "middle"
            g.fillText(keyNames[pc], cx + Math.cos(am) * rr, cy + Math.sin(am) * rr)
        }
        // centre: the key
        g.fillStyle = "#04191B"; g.beginPath(); g.arc(cx, cy, m.r - 6 * Theme.u, 0, 6.2832); g.fill()
        g.strokeStyle = Theme.alpha(Theme.enamelSage, 0.7); g.lineWidth = 1.5; g.stroke()
        g.beginPath(); g.arc(cx, cy, m.r - 10 * Theme.u, 0, 6.2832); g.strokeStyle = "#1F3938"; g.lineWidth = 1; g.stroke()
        g.fillStyle = "#F1EAD2"; g.font = "bold " + Math.round(26 * Theme.u) + "px '" + Theme.sans + "'"; g.textAlign = "center"; g.textBaseline = "middle"
        g.fillText(keyNames[root] || "", cx, cy - 6 * Theme.u)
        g.fillStyle = Theme.screenDim; g.font = Math.round(10.5 * Theme.u) + "px '" + Theme.narrow + "'"
        g.fillText("KEY", cx, cy + 16 * Theme.u)
    }
    function pcAt(x, y) {
        var m = geom(), dx = x - m.cx, dy = y - m.cy, d = Math.sqrt(dx * dx + dy * dy)
        if (d < m.r || d > m.R) return -1
        var a = Math.atan2(dy, dx) + Math.PI / 2; if (a < 0) a += 2 * Math.PI
        return fifths[Math.floor((a / (2 * Math.PI) * 12 + 0.5) % 12)]
    }
    MouseArea { anchors.fill: parent; hoverEnabled: true
        onPositionChanged: (m) => w.hoverPc = w.pcAt(m.x, m.y)
        onExited: w.hoverPc = -1
        onClicked: (m) => { var pc = w.pcAt(m.x, m.y); if (pc >= 0) w.pickRoot(pc) } }
}
