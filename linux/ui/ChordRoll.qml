import QtQuick

// Chord sequencer: eight degree rows (I … VIII) × steps. A chord is one block labelled with its real name
// (Cm7, Abmaj7, G7 …); its width is how long it is held. Click empty = place the chord currently armed on
// the pads; drag the body to move (time or degree); drag the right edge to change the hold; right-click /
// double-click to remove.
Item {
    id: cr
    property var st
    property var dk: st.desk
    property bool compact: true
    property var sel: null
    property int newHold: 2
    signal select(var s)
    signal call(string name, var args)
    readonly property var seq: dk.seq
    readonly property var chords: seq.chords || []
    readonly property int cols: SeqView.cols(seqLen)               // 16 / 32 / 64 steps in view (see SeqView.qml); a viewport, never data
    readonly property int firstStep: SeqView.first(seqLen, seq.page)
    readonly property int seqLen: seq.len
    readonly property real labelW: 36 * Theme.u
    readonly property real viewH: 22 * Theme.u                    // the view strip (16 / 32 / 64, the map, CHASE) above the ruler
    readonly property real headH: viewH + 22 * Theme.u
    readonly property real cellW: bed.width / cols
    readonly property real cellH: bed.height / 8
    readonly property var romans: ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"]
    function rc(c) {
        var x = (c.s - firstStep) * cellW
        var w = Math.max(1, c.len) * cellW - 3
        if (x + w < 0 || x > bed.width) return null
        return { x: x + 1, y: c.deg * cellH + 1, w: w, h: cellH - 2 }
    }

    SeqViewBar { objectName: "viewBar"; x: 0; y: 0; width: cr.width; height: cr.viewH; st: cr.st; onCall: (n, a) => cr.call(n, a) }
    StepRuler { x: labelW; y: viewH; width: bed.width; height: headH - viewH; cols: cr.cols; firstStep: cr.firstStep }
    Item {
        x: 0; y: headH; width: labelW; height: bed.height
        Repeater { model: 8
            Text { y: index * cr.cellH; width: cr.labelW - 6 * Theme.u; height: cr.cellH; horizontalAlignment: Text.AlignRight; verticalAlignment: Text.AlignVCenter
                text: cr.romans[index]; color: Theme.screenDim; font.family: Theme.sans; font.bold: true; font.pixelSize: Math.min(12 * Theme.u, cr.cellH * 0.6) } }
    }
    Item {
        id: bed
        objectName: "chordBed"
        x: labelW; y: headH; width: cr.width - labelW; height: cr.height - headH
        clip: true
        GridBed { anchors.fill: parent; cols: cr.cols; rows: 8; firstStep: cr.firstStep; rowTint: [0, 2, 0, 2, 0, 2, 0, 2]; disabledFrom: cr.seqLen - cr.firstStep }
        Repeater {
            model: cr.chords
            Item {
                id: cb
                readonly property var r: cr.rc(modelData)
                readonly property bool isSel: cr.sel && cr.sel.kind === "chord" && cr.sel.s === modelData.s
                readonly property bool dragging: ma.dragging && ma.dStep === modelData.s
                readonly property color base: Theme.track[modelData.deg % 8]
                visible: r !== null
                x: r ? r.x : 0; y: r ? r.y : 0; width: r ? r.w : 0; height: r ? r.h : 0
                opacity: dragging ? 0.3 : 1
                PhosphorTrace { anchors.fill: parent; selected: cb.isSel; velocity: 0.85; ink: cb.isSel ? Theme.creamHi : Theme.track[st.track] }
                Text { x: 8 * Theme.u; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 14 * Theme.u; elide: Text.ElideRight
                    text: modelData.name; color: "#14231F"; font.family: Theme.sans; font.bold: true; font.pixelSize: Math.min(13 * Theme.u, cr.cellH * 0.62) }
            }
        }
        // drag preview
        Item { visible: ma.dragging; x: ma.gx; y: ma.gy; width: ma.gw; height: cr.cellH - 2
            Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha(ma.gcolor, 0.85); border.color: "#FFF3D2"; border.width: Math.max(1.2, Theme.u * 1.4) }
            Text { x: 15 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: ma.glabel; color: "#22231B"; font.family: Theme.sans; font.bold: true; font.pixelSize: Math.min(13 * Theme.u, cr.cellH * 0.62) } }
        PlayHead { col: seq.playCol >= cr.firstStep && seq.playCol < cr.firstStep + cr.cols && st.playing ? seq.playCol - cr.firstStep : -1
            cellW: cr.cellW; running: st.playing; stepMs: 15000 / Math.max(40, st.bpm || 128) }

        MouseArea {
            id: ma
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            property bool dragging: false
            property string mode: "none"
            property int dStep: -1
            property var orig: null
            property real startX: 0
            property real startY: 0
            property real gx: 0
            property real gy: 0
            property real gw: 0
            property color gcolor: "white"
            property string glabel: ""
            property int rStep: 0
            property int rDeg: 0
            property int rLen: 1
            function hit(px, py) {
                for (var i = cr.chords.length - 1; i >= 0; i--) {
                    var r = cr.rc(cr.chords[i]); if (!r) continue
                    if (px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h) return { i: i, edge: px > r.x + r.w - Math.max(7 * Theme.u, 4) }
                }
                return null
            }
            onPressed: (m) => {
                startX = m.x; startY = m.y
                var h = hit(m.x, m.y)
                if (m.button === Qt.RightButton) { if (h) { cr.call("deskChordClear", [cr.chords[h.i].s]); cr.select(null) }; return }
                if (h) {
                    orig = cr.chords[h.i]; dStep = orig.s; mode = h.edge ? "resize" : "move"
                    rStep = orig.s; rDeg = orig.deg; rLen = orig.len
                    cr.select({ kind: "chord", s: orig.s })
                } else {
                    var step = cr.firstStep + Math.max(0, Math.min(cr.cols - 1, Math.floor(m.x / cr.cellW)))
                    var deg = Math.max(0, Math.min(7, Math.floor(m.y / cr.cellH)))
                    if (step >= cr.seqLen) { mode = "none"; return }
                    cr.call("deskChordSet", [step, deg, cr.newHold])
                    orig = { s: step, deg: deg, len: cr.newHold, name: "" }; dStep = step
                    mode = "create"; rLen = cr.newHold
                    cr.select({ kind: "chord", s: step })
                    cr.call("deskChordDown", [deg, dk.chordSet.brush]); cr.call("deskChordUp", [deg, dk.chordSet.brush])
                }
                dragging = false
            }
            onPositionChanged: (m) => {
                if (!pressed || mode === "none") return
                if (Math.abs(m.x - startX) + Math.abs(m.y - startY) > 3) dragging = true
                if (!dragging) return
                gcolor = Theme.track[(mode === "move" ? Math.max(0, Math.min(7, orig.deg + Math.round((m.y - startY) / cr.cellH))) : orig.deg) % 8]
                glabel = orig.name || ""
                if (mode === "move") {
                    var ds = Math.round((m.x - startX) / cr.cellW), dd = Math.round((m.y - startY) / cr.cellH)
                    rStep = Math.max(0, Math.min(cr.seqLen - 1, orig.s + ds)); rDeg = Math.max(0, Math.min(7, orig.deg + dd)); rLen = orig.len
                    gx = (rStep - cr.firstStep) * cr.cellW + 1; gy = rDeg * cr.cellH + 1; gw = Math.max(1, rLen) * cr.cellW - 3
                } else {
                    var e = cr.firstStep + m.x / cr.cellW
                    rLen = Math.max(1, Math.min(cr.seqLen - orig.s, Math.round(e - orig.s + (mode === "create" ? 0.5 : 0))))
                    gx = (orig.s - cr.firstStep) * cr.cellW + 1; gy = orig.deg * cr.cellH + 1; gw = rLen * cr.cellW - 3
                }
            }
            onReleased: {
                if (dragging) {
                    if (mode === "move") {
                        cr.call("deskChordMove", [orig.s, rStep, rDeg])
                        cr.select({ kind: "chord", s: rStep })
                        cr.call("deskChordLen", [rStep, rLen])
                    } else cr.call("deskChordLen", [orig.s, rLen])
                }
                dragging = false; mode = "none"
            }
            onDoubleClicked: (m) => { var h = hit(m.x, m.y); if (h) { cr.call("deskChordClear", [cr.chords[h.i].s]); cr.select(null) } }
            onWheel: (w) => {                                          // sideways / Shift+wheel: pan the view by a bar
                var dir = (w.angleDelta.x !== 0 ? w.angleDelta.x : w.angleDelta.y) > 0 ? -1 : 1
                if ((w.angleDelta.x !== 0 || (w.modifiers & Qt.ShiftModifier)) && SeqView.canPan(cr.seqLen)) cr.call("deskPage", [SeqView.pageAfter(cr.seqLen, seq.page, dir)])
            }
        }
    }
}
