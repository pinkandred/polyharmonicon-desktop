import QtQuick

// A small icon per effect type.
Canvas {
    id: g
    property string type: "none"
    property color ink: Theme.screenInk
    property real size: 30 * Theme.u
    width: size; height: size
    onTypeChanged: requestPaint(); onInkChanged: requestPaint(); onSizeChanged: requestPaint()
    onPaint: {
        var c = getContext("2d"); c.reset(); c.strokeStyle = ink; c.fillStyle = ink; c.lineWidth = Math.max(1.4, width * 0.08); c.lineCap = "round"; c.lineJoin = "round"
        var w = width, h = height
        if (type === "reverb") { for (var i = 0; i < 4; i++) { c.beginPath(); c.moveTo(w * 0.12, h * (0.2 + i * 0.2)); c.lineTo(w * (0.88 - i * 0.16), h * (0.2 + i * 0.2)); c.stroke() } }
        else if (type === "delay") { for (var d = 0; d < 4; d++) { c.beginPath(); c.arc(w * (0.15 + d * 0.23), h / 2, w * (0.09 - d * 0.012), 0, 6.2832); c.fill() } }
        else if (type === "distortion") { c.beginPath(); c.moveTo(w * 0.1, h * 0.8); c.bezierCurveTo(w * 0.2, h * 0.05, w * 0.35, h * 0.2, w * 0.5, h * 0.2); c.lineTo(w * 0.62, h * 0.2); c.bezierCurveTo(w * 0.72, h * 0.2, w * 0.8, h * 0.95, w * 0.9, h * 0.2); c.stroke() }
        else if (type === "compression") { c.beginPath(); c.moveTo(w * 0.1, h * 0.9); c.lineTo(w * 0.5, h * 0.5); c.quadraticCurveTo(w * 0.62, h * 0.38, w * 0.9, h * 0.32); c.stroke() }
        else if (type === "bit-crusher") { c.beginPath(); c.moveTo(w * 0.1, h * 0.8); c.lineTo(w * 0.1, h * 0.55); c.lineTo(w * 0.3, h * 0.55); c.lineTo(w * 0.3, h * 0.3); c.lineTo(w * 0.5, h * 0.3); c.lineTo(w * 0.5, h * 0.6); c.lineTo(w * 0.7, h * 0.6); c.lineTo(w * 0.7, h * 0.8); c.lineTo(w * 0.9, h * 0.8); c.stroke() }
        else { c.globalAlpha = 0.4; c.beginPath(); c.arc(w / 2, h / 2, w * 0.28, 0, 6.2832); c.setLineDash([3, 3]); c.stroke() }
    }
}
