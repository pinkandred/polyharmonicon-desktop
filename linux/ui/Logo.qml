import QtQuick

// Reference emblem: eight round lobes on slender stems around one circular hub.
Canvas {
    id: c
    property real size: 60
    property color ink: Theme.ink
    width: size; height: size
    onInkChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
        var g = getContext("2d"); g.reset(); g.fillStyle = ink
        var cx = width / 2, cy = height / 2
        for (var i = 0; i < 8; i++) {
            g.save(); g.translate(cx, cy); g.rotate(i * Math.PI / 4)
            // A continuous outline joins each round lobe to the hub; the gaps are
            // the reference's cream teardrops, rather than disconnected ovals.
            g.beginPath(); g.moveTo(-width * 0.025, -height * 0.105)
            g.bezierCurveTo(-width * 0.020, -height * 0.19, -width * 0.024, -height * 0.24, -width * 0.072, -height * 0.265)
            g.bezierCurveTo(-width * 0.145, -height * 0.305, -width * 0.133, -height * 0.467, 0, -height * 0.48)
            g.bezierCurveTo(width * 0.133, -height * 0.467, width * 0.145, -height * 0.305, width * 0.072, -height * 0.265)
            g.bezierCurveTo(width * 0.024, -height * 0.24, width * 0.020, -height * 0.19, width * 0.025, -height * 0.105)
            g.closePath(); g.fill()
            g.restore()
        }
        g.beginPath(); g.arc(cx, cy, width * 0.105, 0, 6.2832); g.fill()
    }
}
