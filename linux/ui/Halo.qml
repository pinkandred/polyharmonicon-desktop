import QtQuick

// Soft light spill around a lit part: many faint rounded rects whose summed opacity falls off like a gaussian, so there is no visible edge or dense ring.
// Size the item to the lit part; the light extends `spread` beyond it. `peak` = opacity right at the part's edge.
Item {
    id: h
    property color color: "#35E8DA"
    property real spread: 14 * Theme.u
    property real peak: 0.30
    property real cornerRadius: 4 * Theme.u
    property real amount: 1
    readonly property int steps: 28
    visible: amount > 0
    // t = distance / spread. Light is brightest hugging the part, drops fast, then trails off in a long dim tail (a tight bloom + a wide haze), reaching 0 at t = 1.
    function fall(t) { return Math.max(0, (0.6 * Math.exp(-11 * t) + 0.4 * Math.exp(-3.4 * t)) - 0.0111) / 0.9889 }
    Repeater {
        model: h.steps
        Rectangle {
            readonly property real g0: h.spread * index / h.steps
            readonly property real g1: h.spread * (index + 1) / h.steps
            x: -g1; y: -g1; width: h.width + 2 * g1; height: h.height + 2 * g1; radius: h.cornerRadius + g1
            color: Theme.alpha(h.color, h.peak * h.amount * (h.fall(g0 / h.spread) - h.fall(g1 / h.spread)))
        }
    }
}
