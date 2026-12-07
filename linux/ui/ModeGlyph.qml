import QtQuick

// Tiny line glyphs for the mode keys.
Canvas {
    id: g
    property string kind: "grid"
    property real size: 20
    property color ink: "#DCE8D8"
    width: size; height: size
    onKindChanged: requestPaint(); onInkChanged: requestPaint(); onSizeChanged: requestPaint()
    onPaint: {
        var c = getContext("2d"); c.reset(); c.strokeStyle = ink; c.fillStyle = ink; c.lineWidth = Math.max(1.4, width * 0.09); c.lineCap = "round"
        var w = width, h = height
        switch (kind) {
        case "grid": for (var i = 0; i < 3; i++) for (var j = 0; j < 3; j++) c.fillRect(w * (0.10 + i * 0.32), h * (0.10 + j * 0.32), w * 0.22, h * 0.22); break
        case "play": c.beginPath(); c.moveTo(w * 0.22, h * 0.10); c.lineTo(w * 0.90, h * 0.5); c.lineTo(w * 0.22, h * 0.90); c.closePath(); c.stroke(); break
        case "wave": var xs = [0.08, 0.24, 0.40, 0.56, 0.72, 0.88], hs = [0.25, 0.7, 0.45, 0.9, 0.5, 0.2]
            for (var k = 0; k < 6; k++) { c.beginPath(); c.moveTo(w * xs[k], h * (0.5 - hs[k] / 2)); c.lineTo(w * xs[k], h * (0.5 + hs[k] / 2)); c.stroke() } break
        case "gear": c.beginPath(); c.arc(w / 2, h / 2, w * 0.22, 0, 6.2832); c.stroke()
            for (var m = 0; m < 8; m++) { c.save(); c.translate(w / 2, h / 2); c.rotate(m * Math.PI / 4); c.beginPath(); c.moveTo(0, -h * 0.30); c.lineTo(0, -h * 0.44); c.stroke(); c.restore() } break
        case "dots": for (var p = 0; p < 3; p++) for (var q = 0; q < 3; q++) { c.beginPath(); c.arc(w * (0.18 + p * 0.32), h * (0.18 + q * 0.32), w * 0.07, 0, 6.2832); c.fill() } break
        case "sliders": for (var s = 0; s < 3; s++) { var x = w * (0.2 + s * 0.3); c.beginPath(); c.moveTo(x, h * 0.1); c.lineTo(x, h * 0.9); c.stroke(); c.fillRect(x - w * 0.09, h * (0.25 + (s * 0.23) % 0.5), w * 0.18, h * 0.16) } break
        case "keys": c.strokeRect(w * 0.08, h * 0.15, w * 0.84, h * 0.7)
            for (var n = 1; n < 4; n++) { c.beginPath(); c.moveTo(w * (0.08 + n * 0.21), h * 0.15); c.lineTo(w * (0.08 + n * 0.21), h * 0.85); c.stroke() }
            c.fillRect(w * 0.20, h * 0.15, w * 0.12, h * 0.4); c.fillRect(w * 0.41, h * 0.15, w * 0.12, h * 0.4); c.fillRect(w * 0.68, h * 0.15, w * 0.12, h * 0.4); break
        }
    }
}
