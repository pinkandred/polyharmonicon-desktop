import QtQuick

// The four operators of the FM engine (C carrier, A, B1, B2) drawn in the routing of the chosen algorithm.
// Arrows are the real modulation masks of that algorithm; the loop is its feedback operator; a ring marks the
// operators you hear.
Canvas {
    id: f
    property var algo: ({ name: "", masks: [0, 0, 0, 0], fb: 3, x: 1, y: 2 })
    property real fdbk: 0            // 0…100
    property real depth: 50
    property color tint: Theme.track[2]
    onAlgoChanged: requestPaint(); onFdbkChanged: requestPaint(); onDepthChanged: requestPaint(); onTintChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    onPaint: {
        var g = getContext("2d"); g.reset()
        var W = width, H = height
        var names = ["C", "A", "B1", "B2"]
        // layout: C at the bottom right, B2 top left … columns by stack depth
        var pos = [[0.80, 0.78], [0.56, 0.50], [0.32, 0.50], [0.10, 0.22]]
        // depth of each op = length of its modulator chain
        function chain(i, seen) { var m = algo.masks[i], best = 0; for (var j = 0; j < 4; j++) if ((m >> j) & 1 && !seen[j]) { seen[j] = 1; best = Math.max(best, 1 + chain(j, seen)); seen[j] = 0 } return best }
        var lvl = [0, 1, 2, 3].map(function (i) { return chain(i, {}) })
        var maxL = Math.max.apply(null, lvl.concat([1]))
        var rowsAt = {}
        var p = []
        for (var i = 0; i < 4; i++) {
            var col = lvl[i]                                 // 0 = carrier column … deeper modulators go left
            rowsAt[col] = (rowsAt[col] || 0) + 1
            p.push({ col: col, row: rowsAt[col] - 1 })
        }
        var cw = W / (maxL + 1)
        var xy = p.map(function (q, i) { return [W - cw * (q.col + 0.5) - 0, H * (0.30 + q.row * 0.34)] })
        var bw = Math.min(46 * Theme.u, cw * 0.7), bh = 32 * Theme.u
        g.font = "bold " + Math.round(11 * Theme.u) + "px '" + Theme.sans + "'"; g.textAlign = "center"; g.textBaseline = "middle"
        // arrows
        g.lineWidth = Math.max(1.6, Theme.u * 1.8); g.strokeStyle = Qt.rgba(1, 1, 1, 0.55); g.fillStyle = Qt.rgba(1, 1, 1, 0.55)
        for (var t = 0; t < 4; t++) for (var m = 0; m < 4; m++) if ((algo.masks[t] >> m) & 1) {
            var a = xy[m], b = xy[t]
            g.beginPath(); g.moveTo(a[0] + bw / 2 * (b[0] > a[0] ? 1 : -1), a[1]); g.lineTo(b[0] - bw / 2 * (b[0] > a[0] ? 1 : -1), b[1]); g.stroke()
            var ang = Math.atan2(b[1] - a[1], b[0] - a[0]), ex = b[0] - bw / 2 * (b[0] > a[0] ? 1 : -1), ey = b[1]
            g.beginPath(); g.moveTo(ex, ey); g.lineTo(ex - 8 * Math.cos(ang - 0.4), ey - 8 * Math.sin(ang - 0.4)); g.lineTo(ex - 8 * Math.cos(ang + 0.4), ey - 8 * Math.sin(ang + 0.4)); g.closePath(); g.fill()
        }
        // boxes
        for (var o = 0; o < 4; o++) {
            var c = xy[o], carrier = o === 0
            var heard = ((algo.x | algo.y) >> o) & 1
            g.fillStyle = carrier ? Theme.mix(tint, "#000000", 0.05) : Theme.mix(tint, "#0B2A2B", 0.72)
            g.strokeStyle = heard ? "#F3E9C8" : Theme.alpha("#F3E9C8", 0.25); g.lineWidth = heard ? 2.2 : 1.2
            g.beginPath(); g.rect(c[0] - bw / 2, c[1] - bh / 2, bw, bh); g.fill(); g.stroke()
            g.fillStyle = carrier ? "#1B241F" : "#E8F0E4"; g.fillText(names[o], c[0], c[1])
            if (algo.fb === o) {           // feedback loop
                g.strokeStyle = Qt.rgba(1, 0.75, 0.4, 0.35 + fdbk / 160); g.lineWidth = Math.max(1.4, Theme.u * 1.6)
                g.beginPath(); g.arc(c[0], c[1] - bh / 2 - 7 * Theme.u, 9 * Theme.u, 0.2 * Math.PI, 2.8 * Math.PI); g.stroke()
            }
        }
        g.fillStyle = Theme.alpha("#E8F0E4", 0.75); g.textAlign = "left"; g.textBaseline = "top"
        g.font = "bold " + Math.round(11.5 * Theme.u) + "px '" + Theme.sans + "'"
        g.fillText("ALGORITHM  " + (algo.name || ""), 6 * Theme.u, 4 * Theme.u)
    }
}
