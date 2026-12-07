import QtQuick

// ADSR shape from four normalised values (0…100): a picture of what the envelope knobs do.
Canvas {
    id: e
    property real a: 10
    property real d: 40
    property real s: 60
    property real r: 30
    property color line: Theme.brass
    property bool fillUnder: true
    onAChanged: requestPaint(); onDChanged: requestPaint(); onSChanged: requestPaint(); onRChanged: requestPaint(); onLineChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    onPaint: {
        var g = getContext("2d"); g.reset()
        g.fillStyle = "#051B1D"; g.fillRect(0, 0, width, height)
        g.strokeStyle = "#25433F"; g.lineWidth = 1; g.strokeRect(0.5, 0.5, width - 1, height - 1)
        var w = width, h = height, pad = Theme.u * 6
        g.strokeStyle = "rgba(90,150,140,0.14)"; g.lineWidth = 1
        for (var i = 1; i < 4; i++) { g.beginPath(); g.moveTo(0, h * i / 4); g.lineTo(w, h * i / 4); g.stroke() }
        for (var j = 1; j < 6; j++) { g.beginPath(); g.moveTo(w * j / 6, 0); g.lineTo(w * j / 6, h); g.stroke() }
        var ax = (a / 100) * w * 0.26 + 4, dx = (d / 100) * w * 0.30 + 4, sx = w * 0.16, rx = (r / 100) * w * 0.30 + 4
        var x0 = pad, x1 = x0 + ax, x2 = x1 + dx, x3 = x2 + sx, x4 = Math.min(w - pad, x3 + rx)
        var top = pad, base = h - pad, sus = base - (base - top) * (s / 100)
        var en = function (t) { return (Math.exp(-4 * t) - Math.exp(-4)) / (1 - Math.exp(-4)) }
        var pts = [[x0, base]], N = 20, k
        for (k = 1; k <= N; k++) { var t = k / N; pts.push([x0 + (x1 - x0) * t, base - (base - top) * (1 - Math.exp(-4 * t)) / (1 - Math.exp(-4))]) }      // attack: fast rise, soft top
        for (k = 1; k <= N; k++) { var t2 = k / N; pts.push([x1 + (x2 - x1) * t2, sus + (top - sus) * en(t2)]) }   // decay
        pts.push([x3, sus])
        for (k = 1; k <= N; k++) { var t3 = k / N; pts.push([x3 + (x4 - x3) * t3, base + (sus - base) * en(t3)]) }   // release
        g.beginPath(); g.moveTo(pts[0][0], pts[0][1])
        for (k = 1; k < pts.length; k++) g.lineTo(pts[k][0], pts[k][1])
        if (fillUnder) { var c = Qt.color(Theme.studio ? Theme.lcd : line); g.lineTo(x4, base); g.lineTo(x0, base); g.closePath(); g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.14); g.fill()
            g.beginPath(); g.moveTo(pts[0][0], pts[0][1]); for (k = 1; k < pts.length; k++) g.lineTo(pts[k][0], pts[k][1]) }
        g.strokeStyle = Theme.studio ? Theme.lcd : line; g.lineWidth = Math.max(1.6, Theme.u * 1.6); g.lineJoin = "round"
        if (Theme.studio) { g.shadowColor = Theme.screenGlow; g.shadowBlur = Theme.u * 7 }
        g.stroke()
        g.shadowBlur = 0
        g.fillStyle = Theme.studio ? "#D9FFF8" : "#EFE6C8"
        if (Theme.studio) { g.shadowColor = Theme.screenGlow; g.shadowBlur = Theme.u * 5 }
        var dots = [[x1, top], [x2, sus], [x3, sus], [x4, base]]
        for (var q = 0; q < dots.length; q++) { g.beginPath(); g.arc(dots[q][0], dots[q][1], Theme.u * 2.2, 0, 6.2832); g.fill() }
    }
}
