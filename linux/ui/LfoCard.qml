import QtQuick

// One modulation LFO (SOUND pages LFO1–3): its shape, rate/depth/wave/sync/division, and MAP — arm it, then touch
// any modulatable knob (in ENGINE) to make that knob its target.
Card {
    id: lc
    accent: tint
    property var pg
    property string page: "LFO1"
    property string mode: "SOUND"
    property color tint: Theme.track[5]
    property bool armed: false
    signal call(string name, var args)
    readonly property var kn: pg && pg[page] ? pg[page].knobs : []
    readonly property int pageIdx: pg && pg[page] ? pg[page].i : 0
    readonly property bool mine: armed && dk.mapping && dk.mapping.idx === (page.slice(-1) - 1) && dk.mapping.bank === (mode === "FX" ? "fx" : "synth")
    property var dk
    // preview: shape from the WAVE knob (SINE TRI SAW SQR RND), phase-shifted by rate so it reads as movement
    Canvas {
        id: pv
        x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: Math.max(28 * Theme.u, Math.min(parent.height * 0.42, parent.height - 114 * Theme.u))
        property real wv: lc.kn.length > 2 ? lc.kn[2].value : 0
        property real dp: lc.kn.length > 1 ? lc.kn[1].value : 0
        onWvChanged: requestPaint(); onDpChanged: requestPaint(); onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
        onPaint: {
            var g = getContext("2d"); g.reset()
            var W = width, H = height, mid = H / 2
            g.fillStyle = "#041719"; g.fillRect(0, 0, W, H)
            g.strokeStyle = "rgba(90,150,140,0.16)"; g.beginPath(); g.moveTo(0, mid); g.lineTo(W, mid); g.stroke()
            var w = Math.min(4, Math.floor(wv / 100 * 5)), depth = 0.15 + 0.8 * dp / 100
            g.strokeStyle = lc.tint; g.lineWidth = Math.max(1.6, Theme.u * 1.6); g.beginPath()
            for (var px = 0; px <= W; px += 2) {
                var t = (px / W * 2) % 1, v
                if (w === 0) v = Math.sin(2 * Math.PI * t)
                else if (w === 1) v = 1 - 4 * Math.abs(t - 0.5)
                else if (w === 2) v = 2 * t - 1
                else if (w === 3) v = t < 0.5 ? 1 : -1
                else v = Math.sin(Math.floor(px / W * 8) * 12.9898) * 2 % 1
                var y = mid - v * depth * (H * 0.42)
                if (px) g.lineTo(px, y); else g.moveTo(px, y)
            }
            g.stroke()
        }
    }
    KnobRow { x: 4 * Theme.u; y: pv.height + 8 * Theme.u; pg: lc.pg; page: lc.page; mode: lc.mode; slots: [0, 1, 2, 3, 4]; tint: lc.tint; dial: 30 * Theme.u; armed: lc.armed
        cellW: (parent.width - 8 * Theme.u) / 5; onCall: (n, a) => lc.call(n, a) }
    Row { x: 8 * Theme.u; y: parent.height - 30 * Theme.u; spacing: 8 * Theme.u
        KeyButton { width: 58 * Theme.u; height: 26 * Theme.u; dark: !lc.mine; active: lc.mine; tint: "#E8C46A"; text: lc.mine ? "ARMED" : "MAP"; fontSize: 10 * Theme.u
            onClicked: lc.call("deskKnob", [lc.mode, lc.pageIdx, 5, lc.mine ? 0 : 100]) }
        Text { anchors.verticalCenter: parent.verticalCenter; text: lc.kn.length > 5 ? "→ " + lc.kn[5].readout : ""; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 10.5 * Theme.u }
    }
}
