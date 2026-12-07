import QtQuick

// One cycle of an oscillator: `wave` 0…100 morphs sine → triangle → saw → square (the SUB engine's WAVE knob positions).
Canvas {
    id: w
    property real wave: 0
    property string name: ""           // SAW | SQR | TRI | SIN — picks an exact shape when given
    property color line: Theme.track[4]
    property var samples: []           // optional: draw these instead (live scope / wavetable frame)
    onWaveChanged: requestPaint(); onNameChanged: requestPaint(); onLineChanged: requestPaint(); onSamplesChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    function shape(t, wv) {        // t 0…1
        if (name === "SAW") return 2 * ((t + 0.5) % 1) - 1
        if (name === "SQR") return t < 0.5 ? 1 : -1
        if (name === "TRI") return 1 - 4 * Math.abs(((t + 0.25) % 1) - 0.5)
        if (name === "SIN") return Math.sin(2 * Math.PI * t)
        var sine = Math.sin(2 * Math.PI * t)
        var tri = 1 - 4 * Math.abs(((t + 0.25) % 1) - 0.5)
        var saw = 2 * ((t + 0.5) % 1) - 1
        var sqr = t < 0.5 ? 1 : -1
        var x = wv / 100 * 3
        if (x < 1) return sine + (tri - sine) * x
        if (x < 2) return tri + (saw - tri) * (x - 1)
        return saw + (sqr - saw) * Math.min(1, x - 2)
    }
    onPaint: {
        var g = getContext("2d"); g.reset()
        g.fillStyle = "#051B1D"; g.fillRect(0, 0, width, height)
        g.strokeStyle = "#25433F"; g.lineWidth = 1; g.strokeRect(0.5, 0.5, width - 1, height - 1)
        var W = width, H = height, mid = H / 2, amp = H * 0.40
        g.strokeStyle = "rgba(90,150,140,0.16)"; g.lineWidth = 1
        g.beginPath(); g.moveTo(0, mid); g.lineTo(W, mid); g.stroke()
        g.strokeStyle = Theme.studio ? Theme.lcd : w.line; g.lineWidth = Math.max(1.6, Theme.u * 1.6); g.lineJoin = "round"
        if (Theme.studio) { g.shadowColor = Theme.screenGlow; g.shadowBlur = Theme.u * 7 }
        g.beginPath()
        if (samples.length > 1) {
            for (var i = 0; i < samples.length; i++) { var x = i / (samples.length - 1) * W, y = mid - samples[i] * amp * 1.6; if (i) g.lineTo(x, y); else g.moveTo(x, y) }
        } else {
            for (var px = 0; px <= W; px += 2) { var v = shape((px / W * 2) % 1, wave), yy = mid - v * amp; if (px) g.lineTo(px, yy); else g.moveTo(px, yy) }
        }
        g.stroke()
    }
}
