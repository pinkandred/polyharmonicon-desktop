import QtQuick

// A supplied enamel knob (assets/physical/knob-*.png: brushed cap, brass rim, knurled skirt; the baked pointer slot was removed from the art).
// The body never turns, so its lighting stays fixed; the pointer slot is a separate item that rotates about the exact centre of the cap
// and follows the parameter value continuously over the usual −135° … +135° sweep. The sprite closest to `capColor` is used
// (teal · sage · mustard · powder blue · lavender · coral · gold · cream); a much darker request darkens the nearest one.
Item {
    id: k
    property real value: 0
    property color capColor: Theme.brass
    property bool dragging: false
    property real angle: -135 + Math.max(0, Math.min(1, value)) * 270
    Behavior on angle { enabled: !k.dragging; NumberAnimation { duration: 45; easing.type: Easing.Linear } }

    // sprite geometry (171 × 187 px): cap centre (84, 79), cap diameter 130
    readonly property real sw: 171
    readonly property real sh: 187
    readonly property real capD: 0.80 * k.width                  // the cap fills 80 % of the dial; the skirt and rim make up the rest
    readonly property real sc: capD / 130
    readonly property real cx: k.width / 2                         // cap centre in knob coordinates
    readonly property real cy: 0.44 * k.height

    readonly property var swatches: [
        { n: "teal", c: "#689D8F" }, { n: "sage", c: "#89A081" }, { n: "mustard", c: "#E8B965" }, { n: "blue", c: "#7DA3BC" },
        { n: "lavender", c: "#B89BB1" }, { n: "coral", c: "#D28A7A" }, { n: "gold", c: "#C9A56B" }, { n: "cream", c: "#E3CBA5" } ]
    function lum(c) { return 0.3 * c.r + 0.59 * c.g + 0.11 * c.b }
    readonly property int pick: {
        var want = Qt.color(capColor), best = 0, bd = 1e9
        for (var i = 0; i < swatches.length; i++) {
            var p = Qt.color(swatches[i].c)
            var d = Math.pow(want.r - p.r, 2) * 2 + Math.pow(want.g - p.g, 2) * 4 + Math.pow(want.b - p.b, 2) * 3
            if (d < bd) { bd = d; best = i }
        }
        return best
    }
    readonly property real tone: Math.max(-0.45, Math.min(0.3, (lum(Qt.color(capColor)) - lum(Qt.color(swatches[pick].c))) * 1.3))
    
    // dots of the travel, on the faceplate around the knob
    Canvas {
        x: k.cx - width / 2; y: k.cy - height / 2; width: k.capD * 1.5; height: width
        onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
        onPaint: {
            var g = getContext("2d"); g.reset()
            var c = width / 2, r = width * 0.455
            g.fillStyle = "#A9987040"
            for (var i = 0; i <= 10; i++) {
                var a = (-135 + i * 27) * Math.PI / 180
                g.beginPath(); g.arc(c + Math.sin(a) * r, c - Math.cos(a) * r, Math.max(0.5, Theme.u * 0.55), 0, 2 * Math.PI); g.fill()
            }
        }
    }
    Image {
        id: body
        objectName: "knobBody"
        x: k.cx - 84 * k.sc; y: k.cy - 79 * k.sc; width: k.sw * k.sc; height: k.sh * k.sc
        source: "assets/physical/knob-" + k.swatches[k.pick].n + ".png"; mipmap: true; smooth: true
    }
    // a much darker request than the nearest enamel: shade the cap (a plain translucent disc, no shader needed)
    Rectangle { visible: k.tone < -0.12; x: k.cx - k.capD * 0.49; y: k.cy - k.capD * 0.49; width: k.capD * 0.98; height: width; radius: width / 2
        color: "#000000"; opacity: Math.min(0.62, -k.tone * 1.25) }
    // the pointer: a slot cut in the cap, turning about the cap centre
    Item {
        id: rotor
        objectName: "knobPointer"
        x: k.cx; y: k.cy; width: 0; height: 0; rotation: k.angle
        Rectangle { x: -width / 2 + k.capD * 0.012; y: -k.capD * 0.43; width: Math.max(1.4, k.capD * 0.056); height: k.capD * 0.27; radius: width / 2
            color: "#F0E6C455"; opacity: 0.55 }                                   // the lit lower lip of the slot
        Rectangle { x: -width / 2; y: -k.capD * 0.44; width: Math.max(1.4, k.capD * 0.052); height: k.capD * 0.27; radius: width / 2
            gradient: Gradient { GradientStop { position: 0; color: "#0E1B19" } GradientStop { position: 1; color: "#243A36" } } }
    }
}
