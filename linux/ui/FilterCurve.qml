import QtQuick

// Low-pass response drawn from cutoff and resonance (both 0…100).
Canvas {
    id: f
    property real cutoff: 65
    property real res: 20
    property color line: Theme.track[4]
    onCutoffChanged: requestPaint(); onResChanged: requestPaint(); onLineChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    onPaint: {
        var g = getContext("2d"); g.reset()
        g.fillStyle = "#051B1D"; g.fillRect(0, 0, width, height)
        g.strokeStyle = "#25433F"; g.lineWidth = 1; g.strokeRect(0.5, 0.5, width - 1, height - 1)
        var W = width, H = height, pad = Theme.u * 6
        g.strokeStyle = "rgba(90,150,140,0.14)"; g.lineWidth = 1
        for (var i = 1; i < 4; i++) { g.beginPath(); g.moveTo(0, H * i / 4); g.lineTo(W, H * i / 4); g.stroke() }
        // frequency axis: log; cutoff knob 0…100 → 60 Hz … 16 kHz
        var fc = Math.log(60) + (cutoff / 100) * (Math.log(16000) - Math.log(60))
        var q = 0.6 + res / 100 * 5.5
        g.beginPath()
        for (var px = 0; px <= W; px += 2) {
            var lf = Math.log(30) + (px / W) * (Math.log(20000) - Math.log(30))
            var r = Math.exp(lf - fc)                               // f / fc
            var mag = 1 / Math.sqrt(Math.pow(1 - r * r, 2) + Math.pow(r / q, 2))   // 2-pole LP
            var db = 20 * Math.log(mag) / Math.LN10
            var y = pad + (H - 2 * pad) * (1 - (db + 30) / 50)
            y = Math.max(pad * 0.4, Math.min(H - pad * 0.4, y))
            if (px) g.lineTo(px, y); else g.moveTo(px, y)
        }
        g.strokeStyle = Theme.studio ? Theme.lcd : f.line; g.lineWidth = Math.max(1.6, Theme.u * 1.6)
        if (Theme.studio) { g.shadowColor = Theme.screenGlow; g.shadowBlur = Theme.u * 7 }
        g.stroke()
        g.shadowBlur = 0
        var c = Qt.color(Theme.studio ? Theme.lcd : f.line); g.lineTo(W, H); g.lineTo(0, H); g.closePath(); g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.12); g.fill()
    }
}
