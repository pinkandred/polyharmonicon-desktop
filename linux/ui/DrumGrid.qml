import QtQuick

// Drum sequencer: sixteen voices (one lane each, named after what is actually loaded) × the steps of a page.
// Click an empty cell to add a hit; click a lit cell to select it (click it again to remove); drag to paint.
// A hit's velocity is its brightness. Micro-timing shows as a small offset marker on the cell.
Item {
    id: dg
    property var st
    property var dk: st.desk
    property bool compact: true
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    readonly property var seq: dk.seq
    readonly property var hits: seq.hits || []
    readonly property var lanes: seq.lanes || []
    readonly property int cols: SeqView.cols(seqLen)               // 16 / 32 / 64 steps in view (see SeqView.qml); a viewport, never data
    readonly property int firstStep: SeqView.first(seqLen, seq.page)
    readonly property int seqLen: seq.len
    readonly property int rowsN: 16
    readonly property real labelW: compact ? 128 * Theme.u : 150 * Theme.u
    readonly property real viewH: 22 * Theme.u                    // the view strip (16 / 32 / 64, the map, CHASE) above the ruler
    readonly property real headH: viewH + 22 * Theme.u
    readonly property real cellW: bed.width / cols
    readonly property real cellH: bed.height / rowsN

    // index for O(1) lookup of hits: key = lane*64+step
    readonly property var hitMap: { var m = {}; for (var i = 0; i < hits.length; i++) m[hits[i].r * 64 + hits[i].s] = hits[i]; return m }

    SeqViewBar { objectName: "viewBar"; x: 0; y: 0; width: dg.width; height: dg.viewH; st: dg.st; onCall: (n, a) => dg.call(n, a) }
    StepRuler { x: labelW; y: viewH; width: bed.width; height: headH - viewH; cols: dg.cols; firstStep: dg.firstStep }

    // lane labels
    Item {
        x: 0; y: headH; width: labelW; height: bed.height
        Repeater {
            model: dg.rowsN
            Item {
                y: index * dg.cellH; width: dg.labelW; height: dg.cellH
                readonly property bool selLane: dg.sel && dg.sel.kind === "drum" && dg.sel.lane === index
                Rectangle { anchors.fill: parent; anchors.margins: 0.5; radius: 3 * Theme.u; color: selLane ? Theme.alpha(Theme.lane(index), 0.18) : "transparent" }
                Rectangle { x: 6 * Theme.u; anchors.verticalCenter: parent.verticalCenter; width: Math.min(11 * Theme.u, dg.cellH * 0.5); height: width; radius: width / 2; color: Theme.lane(index) }
                Text { x: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: index + 1; color: Theme.lcdFaint; font.family: Theme.mono; font.pixelSize: Math.min(10 * Theme.u, dg.cellH * 0.7) }
                Text { x: 44 * Theme.u; width: dg.labelW - 48 * Theme.u; anchors.verticalCenter: parent.verticalCenter
                    text: dg.lanes.length > index ? dg.lanes[index].name : ""; elide: Text.ElideRight
                    color: selLane ? Theme.lcd : Theme.lcdDim; font.family: Theme.sans; font.bold: selLane; font.pixelSize: Math.min(11.5 * Theme.u, dg.cellH * 0.8) }
                MouseArea { anchors.fill: parent; onClicked: dg.select({ kind: "drum", lane: index, step: (dg.sel && dg.sel.kind === "drum" && dg.hitMap[index * 64 + dg.sel.step]) ? dg.sel.step : -1 })
                    onDoubleClicked: dg.call("drumPad", [index]) }
            }
        }
    }

    Item {
        id: bed
        objectName: "drumBed"
        x: labelW; y: headH; width: dg.width - labelW; height: dg.height - headH
        clip: true
        GridBed { anchors.fill: parent; cols: dg.cols; rows: dg.rowsN; firstStep: dg.firstStep
            rowTint: { var t = []; for (var i = 0; i < 16; i++) t.push(i % 2 === 0 ? 0 : 2); return t }
            disabledFrom: dg.seqLen - dg.firstStep }
        // hits
        Repeater {
            model: dg.hits
            Item {
                readonly property int lc: modelData.s - dg.firstStep
                readonly property bool isSel: dg.sel && dg.sel.kind === "drum" && dg.sel.lane === modelData.r && dg.sel.step === modelData.s
                visible: lc >= 0 && lc < dg.cols
                x: (lc + modelData.nudge / 1000) * dg.cellW + 1.5; y: modelData.r * dg.cellH + 1.5
                width: dg.cellW - 3; height: dg.cellH - 3
                PhosphorTrace { anchors.fill: parent; selected: isSel; velocity: modelData.vel; ink: isSel ? Theme.creamHi : Theme.lane(modelData.r) }
                Rectangle { visible: modelData.nudge > 0; x: -modelData.nudge / 1000 * dg.cellW; anchors.verticalCenter: parent.verticalCenter; width: modelData.nudge / 1000 * dg.cellW; height: 1; color: Theme.alpha("#FFF3D2", 0.6) }
                Rectangle { visible: modelData.pin === true; x: parent.width - 7 * Theme.u; y: 1.5 * Theme.u; width: 4 * Theme.u; height: width; radius: width / 2; color: "#FFF3D2"; border.color: "#0B1F21"; border.width: 1 }
            }
        }
        // DRIFT, made visible: hits the machine has ADDED (an outline) and authored hits it has SILENCED (veiled)
        Repeater {
            model: (dk.gen && dk.gen.ghosts) || []
            Item {
                readonly property int lc: modelData.s - dg.firstStep
                visible: lc >= 0 && lc < dg.cols
                x: lc * dg.cellW + 1.5; y: modelData.r * dg.cellH + 1.5; width: dg.cellW - 3; height: dg.cellH - 3
                Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: Theme.alpha(Theme.lane(modelData.r), 0.28)
                    border.color: Theme.alpha(Theme.lane(modelData.r), 0.95); border.width: Math.max(1.2, Theme.u * 1.3) }
            }
        }
        Repeater {
            model: (dk.gen && dk.gen.silenced) || []
            Item {
                readonly property int lc: modelData.s - dg.firstStep
                visible: lc >= 0 && lc < dg.cols
                x: lc * dg.cellW + 1.5; y: modelData.r * dg.cellH + 1.5; width: dg.cellW - 3; height: dg.cellH - 3
                Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: Theme.alpha("#061516", 0.66); border.color: Theme.alpha("#061516", 0.9); border.width: 1 }
                Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 2 * Theme.u; width: parent.width - 4 * Theme.u; height: 1; color: Theme.alpha("#FFF3D2", 0.35) }
            }
        }
        PlayHead { col: seq.playCol >= dg.firstStep && seq.playCol < dg.firstStep + dg.cols && st.playing ? seq.playCol - dg.firstStep : -1
            cellW: dg.cellW; running: st.playing; stepMs: 15000 / Math.max(40, st.bpm || 128) }

        MouseArea {
            id: ma
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            property int paintMode: 0            // 1 add, -1 remove
            property var lastCell: ""
            function cellAt(x, y) { return { lane: Math.max(0, Math.min(15, Math.floor(y / dg.cellH))), step: dg.firstStep + Math.max(0, Math.min(dg.cols - 1, Math.floor(x / dg.cellW))) } }
            function apply(c, first) {
                var key = c.lane * 64 + c.step
                if (c.step >= dg.seqLen) return
                var hit = dg.hitMap[key]
                if (first) {
                    if (!hit) { paintMode = 1; dg.call("deskDrumSet", [c.lane, c.step, true]); dg.call("drumAudition", [c.lane]); dg.select({ kind: "drum", lane: c.lane, step: c.step }) }
                    else if (dg.sel && dg.sel.kind === "drum" && dg.sel.lane === c.lane && dg.sel.step === c.step) { paintMode = -1; dg.call("deskDrumSet", [c.lane, c.step, false]); dg.select({ kind: "drum", lane: c.lane, step: -1 }) }
                    else { paintMode = 0; dg.select({ kind: "drum", lane: c.lane, step: c.step }); dg.call("drumAudition", [c.lane]) }
                } else if (paintMode === 1 && !hit) { dg.call("deskDrumSet", [c.lane, c.step, true]) }
                else if (paintMode === -1 && hit) { dg.call("deskDrumSet", [c.lane, c.step, false]) }
            }
            onPressed: (m) => {
                var c = cellAt(m.x, m.y); lastCell = c.lane + ":" + c.step
                if (m.button === Qt.RightButton) { if (dg.hitMap[c.lane * 64 + c.step]) dg.call("deskDrumSet", [c.lane, c.step, false]); paintMode = 0; return }
                apply(c, true)
            }
            onPositionChanged: (m) => {
                if (!pressed || paintMode === 0) return
                var c = cellAt(m.x, m.y), k = c.lane + ":" + c.step
                if (k !== lastCell) { lastCell = k; apply(c, false) }
            }
            onReleased: paintMode = 0
            onWheel: (w) => {                                          // sideways / Shift+wheel: pan the view by a bar
                var dir = (w.angleDelta.x !== 0 ? w.angleDelta.x : w.angleDelta.y) > 0 ? -1 : 1
                if ((w.angleDelta.x !== 0 || (w.modifiers & Qt.ShiftModifier)) && SeqView.canPan(dg.seqLen)) dg.call("deskPage", [SeqView.pageAfter(dg.seqLen, seq.page, dir)])
            }
        }
    }
}
