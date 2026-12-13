import QtQuick

// Melodic piano roll. Pitch runs vertically, time horizontally; a note is ONE event whose width is its
// duration. Direct manipulation:
//   click empty        create a note (drag right while creating to set its length)
//   drag note body     move it in time and pitch (magnetic to the grid)
//   drag note's edge   change its duration
//   Ctrl/Alt + drag    micro-timing: extremely small steps, no snapping (also works for creation)
//   Shift + click      open the pitch picker (scale tones by default, everything when CHROMATIC), auditioned as you move
//   right-click / double-click a note   delete it
// `compact` is the PLAY sequencer: one octave of scale degrees (8 rows) × 16 steps, like the hardware grid.
Item {
    id: roll
    property var st
    property var dk: st.desk
    property bool compact: false
    property var sel: null
    property int newLen: 0              // length of a freshly clicked note (0 = AUTO)
    property real newVel: 0.7
    signal select(var s)
    signal call(string name, var args)

    readonly property var seq: dk.seq
    readonly property var notes: seq.notes || []
    readonly property bool chromatic: dk.chromatic && !compact
    readonly property int cols: SeqView.cols(seqLen)               // 16 / 32 / 64 steps in view (see SeqView.qml); a viewport, never data
    readonly property int firstStep: SeqView.first(seqLen, seq.page)
    readonly property int seqLen: seq.len
    readonly property var iv: seq.intervals
    readonly property real keysW: compact ? 44 * Theme.u : 62 * Theme.u
    readonly property real viewH: 22 * Theme.u                    // the view strip (16 / 32 / 64, the map, CHASE) above the ruler
    readonly property real headH: viewH + 24 * Theme.u
    property int userOct: -99
    readonly property int viewOct: userOct > -90 ? userOct : autoOct
    readonly property int autoOct: {
        if (!notes.length) return dk.octave
        var ds = notes.map(function (n) { return n.deg }).sort(function (a, b) { return a - b })
        return Math.max(-3, Math.min(3, Math.floor(ds[Math.floor(ds.length / 2)] / 7)))
    }
    readonly property var keyNames: dk.keyNames
    readonly property color trackColor: Theme.track[st.track]

    // ---- rows (top → bottom) ----
    readonly property var rowInfo: {
        var out = [], i
        if (compact) {
            for (i = 0; i < 8; i++) {
                var d = 7 * viewOct + (7 - i)
                out.push({ deg: d, semitone: semisOfDeg(d), label: labelOf(semisOfDeg(d), false), root: (d % 7 + 7) % 7 === 0, tint: (d % 7 + 7) % 7 === 0 ? 3 : 0 })
            }
        } else if (chromatic) {
            for (var s = 12 * (viewOct + 2); s >= 12 * (viewOct - 1); s--) {
                var pc = ((s % 12) + 12) % 12, inSc = iv.indexOf(pc) >= 0
                out.push({ deg: undefined, semitone: s, label: labelOf(s, true), root: pc === 0, black: !isWhite(pc), tint: pc === 0 ? 3 : (inSc ? 1 : 2) })
            }
        } else {
            for (var dd = 7 * (viewOct + 2); dd >= 7 * (viewOct - 1); dd--) {
                var st2 = semisOfDeg(dd)
                out.push({ deg: dd, semitone: st2, label: labelOf(st2, false), root: (dd % 7 + 7) % 7 === 0, tint: (dd % 7 + 7) % 7 === 0 ? 3 : 0 })
            }
        }
        return out
    }
    function isWhite(pc) { return [0, 2, 4, 5, 7, 9, 11].indexOf(pc) >= 0 }
    function semisOfDeg(d) { var o = Math.floor(d / 7), i = ((d % 7) + 7) % 7; return 12 * o + iv[i] }
    function labelOf(semis, withOct) {
        var midi = 48 + dk.root + semis
        return keyNames[((midi % 12) + 12) % 12] + (withOct || true ? (Math.floor(midi / 12) - 1) : "")
    }
    function cellRow(deg) { return 7 - (((deg % 7) + 7) % 7) }

    // row index (top = 0) of a note in the current view, or -1 when it is out of the window
    function rowOfNote(n) {
        if (compact) {
            var idx = ((n.deg % 7) + 7) % 7, oct = Math.floor(n.deg / 7)
            if (idx === 0 && oct === viewOct + 1) return 0
            return 7 - idx
        }
        var i = chromatic ? rowInfo[0].semitone - n.st : rowInfo[0].deg - n.deg
        return (i >= 0 && i < rowInfo.length) ? i : -1
    }

    readonly property real cellW: bed.width / cols
    readonly property real cellH: bed.height / Math.max(1, rowInfo.length)

    // ---- geometry of one note (also used for hit testing) ----
    function noteRect(n) {
        var ri = rowOfNote(n); if (ri < 0) return null
        var x0 = (n.s - firstStep + n.nudge / (100 * 10)) * cellW
        var w = Math.max(cellW * n.len, cellW) - 3
        if (x0 + w < 0 || x0 > bed.width) return null
        return { x: x0 + 1, y: ri * cellH + 1, w: w, h: Math.max(4, cellH - 2) }
    }
    // every event on a melodic track burns in that track's colour
    function pitchColor(n) { return trackColor }

    // ================= layout =================
    // piano / degree keys
    Item {
        id: keys
        x: 0; y: headH; width: keysW; height: bed.height
        clip: true
        Repeater {
            model: rowInfo
            Item {
                y: index * roll.cellH; width: keys.width; height: roll.cellH
                readonly property bool black: modelData.black === true
                Rectangle { anchors.fill: parent; anchors.bottomMargin: 1
                    color: black ? "#0B1F21" : (modelData.root ? Theme.lighter(Theme.shell,0.45) : Theme.shell); opacity: black ? 1 : 0.88
                    border.color: "#061516"; border.width: 0.5 }
                Text { anchors.verticalCenter: parent.verticalCenter; anchors.right: parent.right; anchors.rightMargin: 5 * Theme.u
                    visible: !black && roll.cellH > 9 * Theme.u
                    text: modelData.label; color: modelData.root ? "#201730" : "#38294F"; font.family: Theme.mono; font.bold: modelData.root
                    font.pixelSize: Math.min(Math.max(9, 11 * Theme.u), roll.cellH * 0.75) }
            }
        }
    }
    SeqViewBar { objectName: "viewBar"; x: 0; y: 0; width: roll.width; height: roll.viewH; st: roll.st; onCall: (n, a) => roll.call(n, a) }
    StepRuler { x: keysW; y: viewH; width: bed.width; height: headH - viewH; cols: roll.cols; firstStep: roll.firstStep }

    // the bed: grid + notes
    Item {
        id: bed
        objectName: "rollBed"
        x: keysW; y: headH; width: roll.width - keysW; height: roll.height - headH
        clip: true
        GridBed { anchors.fill: parent; cols: roll.cols; rows: roll.rowInfo.length; firstStep: roll.firstStep
            rowTint: roll.rowInfo.map(function (r) { return r.tint })
            disabledFrom: roll.seqLen - roll.firstStep }

        // notes
        Repeater {
            model: roll.notes
            Item {
                id: nn
                readonly property var rc: roll.noteRect(modelData)
                readonly property bool isSel: roll.sel && roll.sel.kind === "note" && roll.sel.r === modelData.r && roll.sel.s === modelData.s
                readonly property bool dragging: ma.dragging && ma.dRow === modelData.r && ma.dStep === modelData.s
                visible: rc !== null
                x: rc ? rc.x : 0; y: rc ? rc.y : 0; width: rc ? rc.w : 0; height: rc ? rc.h : 0
                opacity: dragging ? 0.28 : 1
                readonly property color base: roll.pitchColor(modelData)
                PhosphorTrace { anchors.fill: parent; selected: nn.isSel; velocity: modelData.vel; automatic: modelData.auto
                    ink: nn.isSel ? Theme.creamHi : nn.base }
                Text { visible: (nn.isSel || roll.compact) && parent.width > Math.max(29, 32 * Theme.u) && parent.height > Math.max(13, 15 * Theme.u)
                    anchors.centerIn: parent; text: modelData.name + (modelData.semi > 0 ? "♯" : modelData.semi < 0 ? "♭" : "")
                    color: Theme.ink; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(9, 11 * Theme.u) }
                Rectangle { visible: modelData.pin === true; x: 3 * Theme.u; y: 2 * Theme.u; width: 4 * Theme.u; height: width; radius: width / 2; color: Theme.creamHi }
                // micro-timing: a hairline where the step would have started
                Rectangle { visible: modelData.nudge > 0; x: -modelData.nudge / 1000 * roll.cellW; width: modelData.nudge / 1000 * roll.cellW; y: parent.height / 2 - 0.5; height: 1
                    color: Theme.alpha("#FFF3D2", 0.6) }
                Rectangle { visible: modelData.nudge > 0; x: -modelData.nudge / 1000 * roll.cellW - 1; y: 1; width: 2; height: parent.height - 2; color: Theme.alpha("#FFF3D2", 0.6) }
                // octave marker (compact view folds octaves onto one row)
                Text { visible: roll.compact && Math.floor(modelData.deg / 7) !== roll.viewOct && !(((modelData.deg % 7) + 7) % 7 === 0 && Math.floor(modelData.deg / 7) === roll.viewOct + 1)
                    anchors.right: parent.right; anchors.rightMargin: 4 * Theme.u; anchors.verticalCenter: parent.verticalCenter
                    text: { var o = Math.floor(modelData.deg / 7) - roll.viewOct; return o > 0 ? "+" + o : "" + o }
                    color: Theme.lcd; font.family: Theme.mono; font.bold: true; font.pixelSize: 8 * Theme.u }
            }
        }

        // DRIFT, made visible: notes the machine has ADDED (ghosts: an outline in the note's colour) and authored notes it has SILENCED (veiled)
        Repeater {
            model: (dk.gen && dk.gen.ghosts) || []
            Item {
                readonly property var rc: roll.noteRect(modelData)
                visible: rc !== null
                x: rc ? rc.x : 0; y: rc ? rc.y : 0; width: rc ? rc.w : 0; height: rc ? rc.h : 0
                Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: Theme.alpha(roll.pitchColor(modelData), 0.30)
                    border.color: Theme.alpha(roll.pitchColor(modelData), 0.95); border.width: Math.max(1.2, Theme.u * 1.3) }
                Text { visible: parent.width > 26 * Theme.u && parent.height > 11 * Theme.u; anchors.verticalCenter: parent.verticalCenter; x: 5 * Theme.u
                    text: modelData.name; color: Theme.alpha(roll.pitchColor(modelData), 0.95); font.family: Theme.sans; font.bold: true; font.pixelSize: Math.min(10 * Theme.u, parent.height * 0.6) }
            }
        }
        Repeater {
            model: (dk.gen && dk.gen.silenced) || []
            Item {
                readonly property var rc: roll.noteRect(modelData)
                visible: rc !== null
                x: rc ? rc.x : 0; y: rc ? rc.y : 0; width: rc ? rc.w : 0; height: rc ? rc.h : 0
                Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: Theme.alpha("#061516", 0.66); border.color: Theme.alpha("#061516", 0.9); border.width: 1 }
                Rectangle { anchors.verticalCenter: parent.verticalCenter; x: 3 * Theme.u; width: parent.width - 6 * Theme.u; height: 1; color: Theme.alpha("#FFF3D2", 0.35) }
            }
        }

        // drag preview
        Item {
            id: ghost
            visible: ma.dragging
            x: ma.gx; y: ma.gy; width: ma.gw; height: roll.cellH - 2
            Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: Theme.alpha(ma.gcolor, 0.85); border.color: "#FFF3D2"; border.width: Math.max(1.2, Theme.u * 1.4) }
            Text { visible: parent.width > 34 * Theme.u; anchors.verticalCenter: parent.verticalCenter; x: 5 * Theme.u; text: ma.glabel; color: "#0B1F21"; font.family: Theme.sans; font.bold: true; font.pixelSize: Math.min(11 * Theme.u, parent.height * 0.62) }
            Text { visible: ma.gfine; anchors.left: parent.left; anchors.bottom: parent.top; text: "+" + (ma.gnudge / 10).toFixed(1) + "%"; color: "#FFF3D2"; font.family: Theme.mono; font.pixelSize: 9 * Theme.u }
        }

        PlayHead { col: seq.playCol >= roll.firstStep && seq.playCol < roll.firstStep + roll.cols && st.playing ? seq.playCol - roll.firstStep : -1
            cellW: roll.cellW; running: st.playing; stepMs: 15000 / Math.max(40, st.bpm || 128) }

        // ---------------- interaction ----------------
        MouseArea {
            id: ma
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            hoverEnabled: true
            property bool dragging: false
            property string mode: "none"        // move | resize | create
            property int dRow: -1
            property int dStep: -1
            property real startX: 0
            property real startY: 0
            property var orig: null
            property bool fine: false
            property double lastPressT: 0
            property string lastPressKey: ""
            // preview geometry
            property real gx: 0
            property real gy: 0
            property real gw: 0
            property color gcolor: "white"
            property string glabel: ""
            property bool gfine: false
            property int gnudge: 0
            // result of the current drag
            property real rP: 0
            property int rRowIdx: 0
            property int rLen: 1

            function isFine(mods) { return (mods & (Qt.ControlModifier | Qt.AltModifier)) !== 0 }
            function fineScale(mods) { return (mods & Qt.AltModifier) ? 0.015 : 0.08 }   // Ctrl = fine, Alt = extremely fine
            function hit(px, py) {
                for (var i = roll.notes.length - 1; i >= 0; i--) {
                    var rc = roll.noteRect(roll.notes[i]); if (!rc) continue
                    if (px >= rc.x - 1 && px <= rc.x + rc.w + 1 && py >= rc.y - 1 && py <= rc.y + rc.h + 1)
                        return { i: i, edge: px > rc.x + rc.w - Math.max(7 * Theme.u, 4) }
                }
                return null
            }
            function magnetic(p) { var r = Math.round(p); return Math.abs(p - r) < 0.17 ? r : p }
            function rowIdxAt(py) { return Math.max(0, Math.min(roll.rowInfo.length - 1, Math.floor(py / roll.cellH))) }
            function pitchOfRow(ri) {          // {deg, semi, semitone} for a view row
                var r = roll.rowInfo[ri]
                return roll.chromatic ? { chrom: true, semitone: r.semitone } : { chrom: false, deg: r.deg, semi: 0 }
            }
            function audition(ri) {
                var p = pitchOfRow(ri)
                roll.call("deskAuditionDown", p.chrom ? [p.semitone, 0, true] : [p.deg, 0, false])
            }
            function commitNote(from, step, ri, len, nudge) {
                var p = pitchOfRow(ri)
                var vel = from ? -1 : roll.newVel
                if (!from && len < 0 && roll.newLen > 0) len = Math.min(roll.newLen, roll.seqLen - step)
                if (p.chrom) roll.call("deskNoteSetSemitone", [from ? from.r : -1, from ? from.s : -1, step, p.semitone, len, nudge, vel])
                else roll.call("deskNoteSet", [from ? from.r : -1, from ? from.s : -1, step, p.deg, p.semi, len, nudge, vel])
            }
            function absX(px) { return roll.firstStep + px / roll.cellW }

            onPressed: (m) => {
                startX = m.x; startY = m.y; fine = isFine(m.modifiers)
                var h = hit(m.x, m.y)
                if (m.button === Qt.RightButton) {
                    if (h) { var n0 = roll.notes[h.i]; roll.call("deskNoteClear", [n0.r, n0.s]); roll.select(null) }
                    return
                }
                if (h && Date.now() - lastPressT < 380 && lastPressKey === roll.notes[h.i].r + ":" + roll.notes[h.i].s) {
                    // a second press on the same note in quick succession = double-click: remove it
                    var nd = roll.notes[h.i]; roll.call("deskNoteClear", [nd.r, nd.s]); roll.select(null); lastPressT = 0; mode = "none"; return
                }
                if (h) { lastPressT = Date.now(); lastPressKey = roll.notes[h.i].r + ":" + roll.notes[h.i].s }
                if (h) {
                    var n = roll.notes[h.i]
                    orig = n; dRow = n.r; dStep = n.s
                    mode = h.edge ? "resize" : "move"
                    roll.select({ kind: "note", r: n.r, s: n.s })
                    dragging = false
                    if (!h.edge) { audition(rowOfOrig()) }
                } else if (m.modifiers & Qt.ShiftModifier) {
                    picker.openAt(m.x, m.y, Math.floor(absX(m.x)), rowIdxAt(m.y))
                    mode = "none"
                } else {
                    // create
                    var ri = rowIdxAt(m.y)
                    var ax = absX(m.x)
                    var p0 = fine ? Math.max(0, ax) : Math.floor(ax)
                    p0 = Math.min(p0, roll.seqLen - 0.001)
                    var st0 = Math.floor(p0 + 1e-9), nu = Math.round((p0 - st0) * 1000)
                    if (st0 >= roll.seqLen) { mode = "none"; return }
                    orig = { s: st0, nudge: nu, len: 1, auto: true, r: -1 }
                    mode = "create"; rRowIdx = ri; rLen = 0
                    commitNote(null, st0, ri, -1, nu)
                    audition(ri)
                    var pp = pitchOfRow(ri)
                    var cellRow = pp.chrom ? roll.cellRow(roll.rateDeg(pp.semitone)) : roll.cellRow(pp.deg)
                    dRow = cellRow; dStep = st0
                    roll.select({ kind: "note", r: cellRow, s: st0 })
                    dragging = false
                }
            }
            function rowOfOrig() {
                var n = orig
                var idx = roll.rowOfNote(n)
                return idx < 0 ? 0 : idx
            }
            onPositionChanged: (m) => {
                if (mode === "none" || !pressed) return
                var f = isFine(m.modifiers)
                if (Math.abs(m.x - startX) + Math.abs(m.y - startY) > 3) dragging = true
                if (!dragging) return
                gfine = f
                if (mode === "move") {
                    var p0 = orig.s + orig.nudge / 1000
                    var dx = (m.x - startX) / roll.cellW * (f ? fineScale(m.modifiers) : 1)
                    var p = p0 + dx
                    if (!f) p = magnetic(p)
                    p = Math.max(0, Math.min(roll.seqLen - 0.001, p))
                    var ri = Math.max(0, Math.min(roll.rowInfo.length - 1, rowOfOrig() + Math.round((m.y - startY) / roll.cellH)))
                    if (ri !== rRowIdx || true) { if (ri !== rRowIdx && dragging) audition(ri) }
                    rP = p; rRowIdx = ri; rLen = orig.len
                    gx = (p - roll.firstStep) * roll.cellW; gy = ri * roll.cellH + 1; gw = Math.max(roll.cellW * orig.len, roll.cellW) - 3
                    gnudge = Math.round((p - Math.floor(p)) * 1000)
                    gcolor = roll.pitchColor(orig); glabel = orig.name
                } else if (mode === "resize" || mode === "create") {
                    var start = orig.s + orig.nudge / 1000
                    var e = absX(m.x)
                    var len = Math.max(1, Math.round(e - start + (mode === "resize" ? 0 : 0.5)))
                    len = Math.min(len, roll.seqLen - orig.s)
                    rLen = len
                    var ri2 = mode === "create" ? rRowIdx : rowOfOrig()
                    gx = (start - roll.firstStep) * roll.cellW + 1; gy = ri2 * roll.cellH + 1; gw = len * roll.cellW - 3
                    gcolor = mode === "create" ? roll.trackColor : roll.pitchColor(orig); glabel = mode === "create" ? "" : orig.name
                    gnudge = orig.nudge
                }
            }
            onReleased: (m) => {
                roll.call("deskAuditionUp", [])
                if (mode === "move" && dragging) {
                    var st1 = Math.floor(rP + 1e-9), nu = Math.round((rP - st1) * 1000)
                    if (nu >= 1000) { st1 += 1; nu = 0 }
                    commitNote({ r: orig.r, s: orig.s }, st1, rRowIdx, -1, nu)
                    // selection follows the note
                    var pp = pitchOfRow(rRowIdx)
                    var cr = pp.chrom ? roll.cellRow(roll.rateDeg(pp.semitone)) : roll.cellRow(pp.deg)
                    roll.select({ kind: "note", r: cr, s: st1 })
                } else if (mode === "resize" && dragging) {
                    roll.call("deskNoteDetail", [orig.r, orig.s, "len", rLen])
                } else if (mode === "create" && dragging && rLen > 0) {
                    roll.call("deskNoteDetail", [dRow, dStep, "len", rLen])
                }
                dragging = false; mode = "none"
            }
            onCanceled: { roll.call("deskAuditionUp", []); dragging = false; mode = "none" }
            onDoubleClicked: (m) => {
                var h = hit(m.x, m.y)
                if (h) { var n = roll.notes[h.i]; roll.call("deskNoteClear", [n.r, n.s]); roll.select(null) }
            }
            onWheel: (w) => {
                if (w.angleDelta.x !== 0 || (w.modifiers & Qt.ShiftModifier)) {        // sideways / Shift+wheel: pan the view by a bar
                    var dir = (w.angleDelta.x !== 0 ? w.angleDelta.x : w.angleDelta.y) > 0 ? -1 : 1
                    if (SeqView.canPan(roll.seqLen)) roll.call("deskPage", [SeqView.pageAfter(roll.seqLen, seq.page, dir)])
                    return
                }
                if (roll.compact) return
                var o = (roll.userOct > -90 ? roll.userOct : roll.autoOct) + (w.angleDelta.y > 0 ? 1 : -1)
                roll.userOct = Math.max(-3, Math.min(3, o))
            }
        }

        // ---------------- pitch picker (SHIFT+click) ----------------
        Item {
            id: picker
            visible: false
            property int step: 0
            property int rowIdx: 0
            property int hoverRow: -1
            anchors.fill: parent
            function openAt(px, py, s, ri) { step = s; rowIdx = ri; hoverRow = ri; visible = true; roll.call("deskAuditionUp", []) }
            function close() { visible = false; roll.call("deskAuditionUp", []) }
            MouseArea { anchors.fill: parent; onClicked: picker.close() }
            Rectangle {
                id: pcol
                readonly property real cw: Math.max(74 * Theme.u, roll.cellW * 2.4)
                x: Math.max(2, Math.min(bed.width - cw - 2, (picker.step - roll.firstStep) * roll.cellW - cw / 2 + roll.cellW / 2)); y: 0
                width: cw; height: bed.height
                radius: 4 * Theme.u; color: Theme.alpha("#04191B", 0.94); border.color: Theme.brass; border.width: Math.max(1, Theme.u)
                Column {
                    anchors.fill: parent; anchors.margins: Theme.u
                    Repeater {
                        model: roll.rowInfo
                        Rectangle {
                            width: pcol.width - 2 * Theme.u; height: (pcol.height - 2 * Theme.u) / roll.rowInfo.length
                            color: picker.hoverRow === index ? Theme.alpha(Theme.brass, 0.35) : (modelData.tint === 3 ? Theme.alpha(Theme.brass, 0.10) : "transparent")
                            Text { anchors.centerIn: parent; text: modelData.label + (roll.chromatic && modelData.tint === 1 ? "  ·" : "")
                                color: picker.hoverRow === index ? "#FFF3D2" : (modelData.tint === 2 ? Theme.lcdFaint : Theme.lcd)
                                font.family: Theme.mono; font.bold: modelData.tint === 3; font.pixelSize: Math.min(11 * Theme.u, parent.height * 0.78) }
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent; hoverEnabled: true
                    function rowAt(y) { return Math.max(0, Math.min(roll.rowInfo.length - 1, Math.floor((y - Theme.u) / ((pcol.height - 2 * Theme.u) / roll.rowInfo.length)))) }
                    onPositionChanged: (m) => { var ri = rowAt(m.y); if (ri !== picker.hoverRow) { picker.hoverRow = ri; ma.audition(ri) } }
                    onPressed: (m) => { var ri = rowAt(m.y); if (ri !== picker.hoverRow) { picker.hoverRow = ri; ma.audition(ri) } }
                    onEntered: ma.audition(picker.hoverRow)
                    onClicked: { ma.commitNote(null, picker.step, picker.hoverRow, -1, 0); picker.close() }
                }
            }
        }
    }

    // helper: chromatic semitone → degree (for selection bookkeeping)
    function rateDeg(semitone) {
        var oct = Math.floor(semitone / 12), within = ((semitone % 12) + 12) % 12, best = 0, bd = 99
        for (var i = 0; i < iv.length; i++) { var d = Math.abs(iv[i] - within); if (d < bd) { bd = d; best = i } }
        return oct * iv.length + best
    }
}
