import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Dialogs

// Polyharmonicon desktop faceplate. One instrument: a permanent shell (transport, patterns, tracks, strum,
// tape machine, mode keys) around a central workspace that morphs with the mode and the selected track.
Window {
    id: win
    visible: true
    width: 1440; height: 810
    minimumWidth: 1000; minimumHeight: 620
    title: "Polyharmonicon"
    color: "#0B1213"

    readonly property var st: panel.state
    readonly property var dk: st.desk
    function call(n, a) { panel.call(n, a === undefined ? [] : a) }

    // ---- which mode the workspace is showing ----
    property string uiMode: "PLAY"
    property var sel: null                       // selected event in the current sequencer view
    readonly property int selTrack: st.track
    onSelTrackChanged: sel = null
    onUiModeChanged: {
        var m = ({ "PLAY": "SEQ", "SEQ": "SEQ", "MOD": "SOUND", "ENGINE": "ENGINE", "FX": "FX", "MIX": "MIX", "SCALE": "SCALE", "PTRN": "PTRN" })[uiMode]
        win.call("deskMode", [m])
    }

    // ---- CHASE: while playing, the sequencer view follows the playhead when it runs off the edge of the window (view state only) ----
    readonly property int playCol: dk.seq && dk.seq.playCol !== undefined ? dk.seq.playCol : -1
    onPlayColChanged: {
        // (a chord track's page is also the window of its discovery-climb pads: the playhead must not move those under your fingers)
        if (!st.playing || !SeqView.chase || playCol < 0 || !(uiMode === "PLAY" || uiMode === "SEQ") || dk.seq.kind === "chord") return
        var len = dk.seq.len
        if (!SeqView.visible(len, dk.seq.page, playCol)) call("deskPage", [SeqView.pageFor(len, playCol)])
    }

    // ---- scale: design units are px at 1672×941 ----
    readonly property real u: Math.max(0.3, Math.min(height / 941, width / 1600))
    readonly property real designW: width / u
    readonly property real designH: height / u
    Binding { target: Theme; property: "u"; value: win.u }
    Binding { target: Theme; property: "designW"; value: win.designW }

    // keyboard: Shift = SHIFT, Space = play/stop, F1–F8 = the eight tracks of the current page, PgDn / PgUp = track page 2 / 1;
    // letters play the pads of the current surface
    readonly property var padKeys: ({
        "49": [0,0],"50": [0,1],"51": [0,2],"52": [0,3],"53": [0,4],"54": [0,5],"55": [0,6],"56": [0,7],
        "81": [1,0],"87": [1,1],"69": [1,2],"82": [1,3],"84": [1,4],"89": [1,5],"85": [1,6],"73": [1,7],
        "65": [2,0],"83": [2,1],"68": [2,2],"70": [2,3],"71": [2,4],"72": [2,5],"74": [2,6],"75": [2,7],
        "90": [3,0],"88": [3,1],"67": [3,2],"86": [3,3],"66": [3,4],"78": [3,5],"77": [3,6],"44": [3,7] })
    property var heldKeys: ({})
    // Delete / arrow keys act on the selected event of the current sequencer view (same actions as the mouse gestures)
    function deleteSelected() {
        var x = sel; if (!x) return
        if (x.kind === "note") call("deskNoteClear", [x.r, x.s])
        else if (x.kind === "chord") call("deskChordClear", [x.s])
        else if (x.kind === "drum" && x.step >= 0) call("deskDrumSet", [x.lane, x.step, false])
        sel = null
    }
    function moveSelected(dir, mods) {
        var x = sel; if (!x) return
        if (x.kind === "note") {
            var n = (dk.seq.notes || []).filter(function (q) { return q.r === x.r && q.s === x.s })[0]; if (!n) return
            var ns = n.s, nu = n.nudge
            if (mods & Qt.AltModifier) nu = Math.max(0, Math.min(999, nu + dir)); else ns = Math.max(0, Math.min(dk.seq.len - 1, n.s + dir))
            call("deskNoteSet", [n.r, n.s, ns, n.deg, n.semi, -1, nu, -1])
            sel = { kind: "note", r: n.r, s: ns }
        } else if (x.kind === "chord") {
            var c = (dk.seq.chords || []).filter(function (q) { return q.s === x.s })[0]; if (!c) return
            var to = Math.max(0, Math.min(dk.seq.len - 1, c.s + dir)); call("deskChordMove", [c.s, to, c.deg]); sel = { kind: "chord", s: to }
        } else if (x.kind === "drum" && x.step >= 0) {
            var ns2 = Math.max(0, Math.min(dk.seq.len - 1, x.step + dir)); call("deskDrumSet", [x.lane, x.step, false]); call("deskDrumSet", [x.lane, ns2, true]); sel = { kind: "drum", lane: x.lane, step: ns2 }
        }
    }
    function padAction(rc) {
        var p = dk.perf
        if (uiMode !== "PLAY") return null
        if (p.kind === "melodic") return { down: ["padDown", [["mel", rc[0], rc[1]]]], up: ["padUp", [["mel", rc[0], rc[1]]]] }
        if (p.kind === "drum" && rc[0] < 2) return { down: ["drumPad", [rc[0] * 8 + rc[1]]], up: null }
        if (p.kind === "chord" && rc[0] < 4) { var v = p.rows[rc[0]][rc[1]]; return { down: ["deskChordDown", [v.deg, v.var]], up: ["deskChordUp", [v.deg, v.var]] } }
        return null
    }
    Item {
        anchors.fill: parent; focus: true
        Keys.onPressed: (e) => {
            if (e.isAutoRepeat) return
            if (e.key === Qt.Key_Shift) win.call("shift", [true])
            else if (e.key === Qt.Key_Space) { win.call("playKey"); e.accepted = true }
            else if (e.key >= Qt.Key_F1 && e.key <= Qt.Key_F8) win.call("deskTrack", [dk.trackPage * 8 + e.key - Qt.Key_F1])
            else if (e.key === Qt.Key_PageDown) { win.call("deskTrackPage", [1]); e.accepted = true }
            else if (e.key === Qt.Key_PageUp) { win.call("deskTrackPage", [0]); e.accepted = true }
            else if ((e.key === Qt.Key_Delete || e.key === Qt.Key_Backspace) && win.sel) { win.deleteSelected(); e.accepted = true }
            else if ((e.key === Qt.Key_Left || e.key === Qt.Key_Right) && win.sel) { win.moveSelected(e.key === Qt.Key_Right ? 1 : -1, e.modifiers); e.accepted = true }
            else if (win.padKeys[e.key] !== undefined && !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
                var a = win.padAction(win.padKeys[e.key])
                if (a) { win.heldKeys[e.key] = a; win.call(a.down[0], a.down[1]) }
            }
        }
        Keys.onReleased: (e) => {
            if (e.isAutoRepeat) return
            if (e.key === Qt.Key_Shift) win.call("shift", [false])
            else if (win.heldKeys[e.key] !== undefined) {
                var a = win.heldKeys[e.key]; if (a.up) win.call(a.up[0], a.up[1]); delete win.heldKeys[e.key]
            }
        }
    }

    FileDialog {
        id: importDialog
        title: "Import audio"
        nameFilters: ["WAV audio (*.wav *.WAV)", "All files (*)"]
        visible: st.display !== undefined && st.display.importing === true
        onAccepted: win.call("importFile", [selectedFile.toString().replace("file://", "")])
        onRejected: win.call("importCancel")
    }

    // ---- cabinet: dark surround with restrained wood end-cheeks ----
    Rectangle { anchors.fill: parent
        gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#0F1A1B" } GradientStop { position: 1; color: "#070D0E" } } }
    Rectangle { id: woodL; x: 0; width: frameW; height: parent.height
        gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.woodLo } GradientStop { position: 0.5; color: Theme.woodHi } GradientStop { position: 1; color: Theme.wood } }
        Image { anchors.fill: parent; source: Theme.studio ? "assets/skin/wood-v.jpg" : "assets/physical/wood-rail-photo.png"; fillMode: Theme.studio ? Image.Stretch : Image.Stretch; mipmap: true }
        Rectangle { anchors.right: parent.right; width: 1.2 * u; height: parent.height; color: "#59170904" }
    }
    Rectangle { id: woodR; anchors.right: parent.right; width: frameW; height: parent.height
        gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.wood } GradientStop { position: 0.5; color: Theme.woodHi } GradientStop { position: 1; color: Theme.woodLo } }
        Image { anchors.fill: parent; source: Theme.studio ? "assets/skin/wood-v.jpg" : "assets/physical/wood-rail-photo.png"; mirror: true; mipmap: true }
        Rectangle { anchors.left: parent.left; width: 1.2 * u; height: parent.height; color: "#59170904" }
    }

    // top / bottom rails close the wood frame around the cabinet
    Repeater { model: 2
        Rectangle { y: index === 0 ? 0 : win.height - height; width: win.width; height: railH
            gradient: Gradient { orientation: Gradient.Vertical
                GradientStop { position: 0; color: index === 0 ? Theme.woodLo : Theme.woodHi } GradientStop { position: 0.5; color: Theme.wood } GradientStop { position: 1; color: index === 0 ? Theme.woodHi : Theme.woodLo } }
            Image { anchors.fill: parent; source: Theme.studio ? "assets/skin/wood-h.jpg" : "assets/physical/wood-rail-photo.png"; fillMode: Image.Stretch; opacity: Theme.studio ? 1 : 0.55; mipmap: true }
            Rectangle { y: index === 0 ? parent.height - height : 0; width: parent.width; height: 1.2 * u; color: "#59170904" } } }

    // wood trim between the instrument and the SR-1 tape machine
    Rectangle { id: woodMid; x: win.width - m - tapeW - g + 0.5 * u; y: railH; width: g - u; height: win.height - 2 * railH
        gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.woodLo } GradientStop { position: 0.45; color: Theme.woodHi } GradientStop { position: 1; color: Theme.wood } }
        Image { anchors.fill: parent; source: Theme.studio ? "assets/skin/wood-v.jpg" : "assets/physical/wood-rail-photo.png"; mipmap: true; opacity: Theme.studio ? 1 : 0.9 }
        Rectangle { anchors.left: parent.left; width: 1.2 * u; height: parent.height; color: "#59170904" }
        Rectangle { anchors.right: parent.right; width: 1.2 * u; height: parent.height; color: "#59170904" }
        Rectangle { x: 2 * u; width: u; height: parent.height; color: "#30FFD9A0" } }

    // studio skin: lacquer sheen across the walnut, and the dark cabinet well casts a soft shadow onto the wood
    Item { visible: Theme.studio; anchors.fill: parent
        Rectangle { x: 0; width: parent.width; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#00FFFFFF" } GradientStop { position: 0.12; color: "#12FFE2B0" } GradientStop { position: 0.2; color: "#00FFFFFF" }
            GradientStop { position: 0.8; color: "#00FFFFFF" } GradientStop { position: 0.9; color: "#0AFFE2B0" } GradientStop { position: 1; color: "#00FFFFFF" } } }
        Rectangle { x: frameW; width: 7 * u; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#80000000" } GradientStop { position: 1; color: "#00000000" } } }
        Rectangle { x: parent.width - frameW - 7 * u; width: 7 * u; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#00000000" } GradientStop { position: 1; color: "#80000000" } } }
        Rectangle { y: railH; width: parent.width; height: 6 * u; gradient: Gradient { GradientStop { position: 0; color: "#80000000" } GradientStop { position: 1; color: "#00000000" } } }
        Rectangle { y: parent.height - railH - 6 * u; width: parent.width; height: 6 * u; gradient: Gradient { GradientStop { position: 0; color: "#00000000" } GradientStop { position: 1; color: "#80000000" } } }
    }

    // wood case thickness (the walnut cheeks and rails around the cabinet)
    readonly property real frameW: 20 * u
    readonly property real railH: 13 * u

    // studio skin: turned and polished walnut. The frame is a rounded moulding lit from the top left: a bright crown on the lit side, falling to shade on the far side,
    // a bevelled lip against the cabinet, a lacquer streak, and mitred corner joints. Painted over the grain, under the instrument.
    Item { id: woodFinish; visible: Theme.studio; anchors.fill: parent
        // left cheek
        Rectangle { x: 0; width: frameW; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#58000000" } GradientStop { position: 0.12; color: "#10000000" } GradientStop { position: 0.34; color: "#58FFE0B0" }
            GradientStop { position: 0.55; color: "#14FFE0B0" } GradientStop { position: 0.85; color: "#2E000000" } GradientStop { position: 1; color: "#70000000" } } }
        // right cheek
        Rectangle { x: parent.width - frameW; width: frameW; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#60000000" } GradientStop { position: 0.15; color: "#1CFFE0B0" } GradientStop { position: 0.38; color: "#34FFE0B0" }
            GradientStop { position: 0.7; color: "#18000000" } GradientStop { position: 1; color: "#7A000000" } } }
        // top rail
        Rectangle { x: frameW; width: parent.width - 2 * frameW; height: railH; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#58000000" } GradientStop { position: 0.14; color: "#10000000" } GradientStop { position: 0.36; color: "#60FFE0B0" }
            GradientStop { position: 0.6; color: "#14FFE0B0" } GradientStop { position: 0.88; color: "#30000000" } GradientStop { position: 1; color: "#74000000" } } }
        // bottom rail (the cabinet looks down on its top edge, so the crown is higher up and the lower half is in shade)
        Rectangle { x: frameW; y: parent.height - railH; width: parent.width - 2 * frameW; height: railH; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#66000000" } GradientStop { position: 0.2; color: "#14FFE0B0" } GradientStop { position: 0.4; color: "#42FFE0B0" }
            GradientStop { position: 0.7; color: "#10000000" } GradientStop { position: 1; color: "#80000000" } } }
        // the trim between the instrument and the tape machine is the same moulding
        Rectangle { x: woodMid.x; y: railH; width: woodMid.width; height: parent.height - 2 * railH; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#50000000" } GradientStop { position: 0.3; color: "#52FFE0B0" } GradientStop { position: 0.6; color: "#10FFE0B0" } GradientStop { position: 1; color: "#60000000" } } }
        // lacquer streak: one long soft highlight down the left cheek and across the top rail
        Rectangle { x: frameW * 0.32; y: railH; width: frameW * 0.16; height: parent.height - 2 * railH; radius: width / 2; opacity: 0.55
            gradient: Gradient { GradientStop { position: 0; color: "#00FFF4D8" } GradientStop { position: 0.25; color: "#50FFF4D8" } GradientStop { position: 0.6; color: "#18FFF4D8" } GradientStop { position: 1; color: "#00FFF4D8" } } }
        Rectangle { x: frameW; y: railH * 0.34; width: parent.width - 2 * frameW; height: railH * 0.14; radius: height / 2; opacity: 0.5
            gradient: Gradient { orientation: Gradient.Horizontal; GradientStop { position: 0; color: "#00FFF4D8" } GradientStop { position: 0.2; color: "#48FFF4D8" } GradientStop { position: 0.7; color: "#14FFF4D8" } GradientStop { position: 1; color: "#00FFF4D8" } } }
        // bevelled lip where the wood meets the cabinet: a lit edge facing the light, a dark one away from it
        Rectangle { x: frameW - 1.4 * u; y: railH; width: 1.4 * u; height: parent.height - 2 * railH; color: "#40FFE8C0" }
        Rectangle { x: parent.width - frameW; y: railH; width: 1.4 * u; height: parent.height - 2 * railH; color: "#66000000" }
        Rectangle { x: frameW; y: railH - 1.4 * u; width: parent.width - 2 * frameW; height: 1.4 * u; color: "#46FFE8C0" }
        Rectangle { x: frameW; y: parent.height - railH; width: parent.width - 2 * frameW; height: 1.4 * u; color: "#70000000" }
        // mitred corners: a dark seam with a light edge beside it, as in a picture frame
        Canvas { anchors.fill: parent
            onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
            onPaint: {
                var g = getContext("2d"); g.reset()
                var fw = win.frameW, rh = win.railH, W = width, H = height, u1 = Math.max(1, win.u)
                var corners = [[0, 0, fw, rh], [W, 0, W - fw, rh], [0, H, fw, H - rh], [W, H, W - fw, H - rh]]
                for (var i = 0; i < corners.length; i++) {
                    var c = corners[i]
                    g.strokeStyle = "rgba(20,8,2,0.62)"; g.lineWidth = u1 * 1.1
                    g.beginPath(); g.moveTo(c[0], c[1]); g.lineTo(c[2], c[3]); g.stroke()
                    g.strokeStyle = "rgba(255,226,170,0.30)"; g.lineWidth = u1 * 0.8
                    g.beginPath(); g.moveTo(c[0] + u1 * 1.1, c[1]); g.lineTo(c[2] + u1 * 1.1, c[3]); g.stroke()
                }
            }
        }
    }

    // ---- layout (design units × u) ----
    readonly property real m: 26 * u                       // outer margin from window edge
    readonly property real g: 10 * u
    readonly property real leftW: 272 * u
    readonly property real strumW: 96 * u
    readonly property real tapeW: Math.max(206, Math.min(250, 250 - Math.max(0, 1500 - designW) * 0.3)) * u
    readonly property real topH: 96 * u
    readonly property real botH: 62 * u
    readonly property real bodyY: m - 6 * u + topH + g
    readonly property real bodyH: height - bodyY - (m - 6 * u) - botH - g
    readonly property real centerX: m + leftW + g + strumW + g
    readonly property real centerW: width - m - tapeW - g - centerX

    TopBar { id: topBar; x: m; y: m - 6 * u; width: win.width - 2 * m - tapeW - g; height: topH; st: win.st; onCall: (n, a) => win.call(n, a) }
    PatternsPanel { id: patterns; x: m; y: bodyY; width: leftW; height: bodyH * 0.475; st: win.st; onCall: (n, a) => win.call(n, a) }
    TracksPanel { x: m; y: patterns.y + patterns.height + g; width: leftW; height: bodyH - patterns.height - g; st: win.st; onCall: (n, a) => win.call(n, a) }
    StrumStrip { x: m + leftW + g; y: bodyY; width: strumW; height: bodyH; st: win.st; onCall: (n, a) => win.call(n, a) }
    TapePanel { meters: panel.meters; x: win.width - m - tapeW + 4.75 * u; y: m - 6 * u; width: tapeW; height: win.height - 2 * (m - 6 * u); st: win.st; onCall: (n, a) => win.call(n, a) }
    ModeBar { id: modeBar; x: m; y: win.height - (m - 6 * u) - botH; width: win.width - 2 * m - tapeW - g; height: botH; st: win.st; current: win.uiMode; onPick: (k) => win.uiMode = k }

    // the instrument's own short read-out ("COPIED", "PASTED", "MUTATE"…): a small pill over the workspace, then gone
    Rectangle {
        id: toast
        readonly property string txt: (st.overlay && st.overlay.label) ? st.overlay.label + (st.overlay.value ? "  ·  " + st.overlay.value : "") : ""
        visible: txt.length > 0
        x: centerX + (centerW - width) / 2; y: bodyY + bodyH - height - 8 * u; z: 40
        width: toastText.implicitWidth + 28 * u; height: 28 * u; radius: 14 * u
        color: Theme.alpha("#04191B", 0.92); border.color: Theme.brass; border.width: Math.max(1, u)
        Text { id: toastText; anchors.centerIn: parent; text: toast.txt; color: Theme.brassHi; font.family: Theme.mono; font.bold: true; font.pixelSize: 12 * u; font.letterSpacing: 1 * u }
    }
    SampleBrowser { st: win.st; z: 50; onCall: (n, a) => win.call(n, a) }

    // ---- the morphing workspace ----
    Item {
        id: stage
        x: centerX; y: bodyY; width: centerW; height: bodyH
        Workspace { anchors.fill: parent; st: win.st; uiMode: win.uiMode; sel: win.sel
            onSelect: (s) => win.sel = s; onOpenEngine: win.uiMode = "ENGINE"; onOpenFx: (t, sl) => { win.call("deskTrack", [t]); win.uiMode = "FX"; win.call("deskFxSelect", [sl]) }; onCall: (n, a) => win.call(n, a) }
    }
}
