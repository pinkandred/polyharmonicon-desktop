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

    // One injection-moulded shell with a rolled edge and a fine stippled finish.
    Rectangle {
        anchors.fill: parent; radius: 26*u; color: Theme.darker(Theme.finish.shell,0.44)
        Rectangle {
            anchors.fill: parent; anchors.margins: 2*u; anchors.bottomMargin: 9*u; radius: 24*u
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.lighter(Theme.finish.shell,0.81) }
                GradientStop { position: 0.012; color: Theme.lighter(Theme.finish.shell,Theme.night ? 0.095 : 0.32) }
                GradientStop { position: 0.56; color: Theme.finish.shell }
                GradientStop { position: 0.99; color: Theme.darker(Theme.finish.shell,0.045) }
                GradientStop { position: 1; color: Theme.night ? "#080F20" : Theme.shellShadow }
            }
            Image { anchors.fill: parent; anchors.margins: 9*u; source: "assets/physical/phosphor-grain.png"; fillMode: Image.Tile; opacity: 0.055 }
        }
    }
    // Flush slotted fasteners, clear of the playable area.
    Repeater {
        model: 4
        Rectangle {
            width: 13*u; height: width; radius: width/2
            x: index%2 ? win.width-26*u : 13*u
            y: index<2 ? 15*u : win.height-29*u
            gradient: Gradient {
                GradientStop { position: 0; color: "#716781" }
                GradientStop { position: 1; color: "#F7F4FF" }
            }
            Rectangle {
                anchors.centerIn: parent; width: 10*u; height: width; radius: width/2
                gradient: Gradient {
                    GradientStop { position: 0; color: "#F4F1F9" }
                    GradientStop { position: 0.55; color: "#B7B0C5" }
                    GradientStop { position: 1; color: "#81798E" }
                }
                Rectangle { anchors.centerIn: parent; width: parent.width*0.8; height: Math.max(1,1.5*u); color: "#514A60"; rotation: index*52+16 }
            }
        }
    }
    // ---- layout (design units × u) ----
    readonly property real m: 28*u
    readonly property real g: 14*u
    readonly property real bodyY: 130*u
    readonly property real bodyH: height-bodyY-110*u
    readonly property bool radial: uiMode==="PLAY" && st.trackType==="melodic"
    readonly property real diameter: Math.min(bodyH, width-1010*u)
    readonly property real centerX: m+104*u+(radial ? diameter+g : 0)
    readonly property real centerW: width-m-centerX
    readonly property real stageY: bodyY
    TopBar { x:m; y:20*u; width:win.width-2*m; height:96*u; st:win.st; onCall:(n,a)=>win.call(n,a) }
    StrumStrip { x:m; y:bodyY; width:90*u; height:bodyH; st:win.st; onCall:(n,a)=>win.call(n,a) }
    Loader {
        active: win.radial
        x: m+104*u; y: bodyY+(bodyH-height)/2; width: diameter; height: width
        sourceComponent: Component {
            Image {
                id: rose
                source: "assets/rose.jpg"; mipmap:true
                Repeater {
                    model:32
                    Item {
                        objectName:"melPad"+index
                        readonly property int row: Math.floor(index/8)
                        readonly property int col: index%8
                        readonly property var note: win.dk.perf.rows?.[row]?.[col]
                        readonly property real angle: (index%16+(index<16 ? 0 : 0.5))*Math.PI/8
                        readonly property real distance: rose.width*(index<16 ? 0.395 : 0.258)
                        width: rose.width*(index<16 ? 0.124 : 0.096); height: width
                        x: rose.width*0.495+distance*Math.sin(angle)-width/2
                        y: rose.height*0.493-distance*Math.cos(angle)-height/2
                        scale: press.pressed ? 0.93 : 1
                        Behavior on scale { NumberAnimation { duration: 45 } }
                        Image { anchors.fill: parent; source:"assets/ivory.png"; mipmap:true }
                        Rectangle { anchors.centerIn: parent; width:parent.width*0.8; height:width; radius:width/2
                            color: press.pressed ? "#EBFF9A21" : parent.note?.root ? "#82F28843" : "transparent" }
                        Text { anchors.centerIn:parent; text:parent.note?.name || ""; font.family:Theme.sans; font.bold:true
                            color:"#401117"; font.pixelSize:parent.width*0.26 }
                        MouseArea {
                            id:press; anchors.fill:parent
                            onPressed: win.call("padDown",[["mel",parent.row,parent.col]])
                            onReleased: win.call("padUp",[["mel",parent.row,parent.col]])
                            onCanceled: win.call("padUp",[["mel",parent.row,parent.col]])
                        }
                    }
                }
                Item {
                    anchors.centerIn:parent; width:parent.width*0.43; height:width
                    visible:win.st.playing && win.playCol>=0
                    rotation:win.playCol*22.5
                    Rectangle { anchors.horizontalCenter:parent.horizontalCenter; width:11*u; height:width; radius:width/2; color:"#FFF3BC"; border.color:"#A35306" }
                }
            }
        }
    }
    PatternsPanel { x:centerX; y:bodyY+bodyH-198*u; width:centerW; height:100*u; st:win.st; onCall:(n,a)=>win.call(n,a) }
    TracksPanel { x:centerX; y:bodyY+bodyH-88*u; width:centerW; height:88*u; st:win.st; onCall:(n,a)=>win.call(n,a) }
    ModeBar { x:m; y:win.height-85*u; width:win.width-2*m-195*u; height:60*u; st:win.st; current:win.uiMode; onPick:(k)=>win.uiMode=k }
    KeyButton { objectName:"deckOpen"; anchors.right:parent.right; anchors.rightMargin:m; y:win.height-80*u
        width:176*u; height:50*u; text:"SR–1   /   TAPE"; active:win.dk.tape.on; onClicked:deck.open() }
    Popup {
        id:deck; x:win.width-width-m; y:10*u; width:282*u; height:win.height-20*u; padding:12*u; modal:true; focus:true
        background:Rectangle { radius:12*u; color:Theme.finish.shell; border.color:Theme.brass }
        contentItem:TapePanel { meters:panel.meters; st:win.st; onCall:(n,a)=>win.call(n,a) }
    }

    // the instrument's own short read-out ("COPIED", "PASTED", "MUTATE"…): a small pill over the workspace, then gone
    Rectangle {
        id: toast
        readonly property string txt: (st.overlay && st.overlay.label) ? st.overlay.label + (st.overlay.value ? "  ·  " + st.overlay.value : "") : ""
        visible: txt.length > 0
        x: centerX + (centerW - width) / 2; y: bodyY + bodyH - 210*u - height - 8 * u; z: 40
        width: toastText.implicitWidth + 28 * u; height: 28 * u; radius: 14 * u
        color: Theme.alpha("#04191B", 0.92); border.color: Theme.brass; border.width: Math.max(1, u)
        Text { id: toastText; anchors.centerIn: parent; text: toast.txt; color: Theme.brassHi; font.family: Theme.mono; font.bold: true; font.pixelSize: 12 * u; font.letterSpacing: 1 * u }
    }
    SampleBrowser { st: win.st; z: 50; onCall: (n, a) => win.call(n, a) }

    // ---- the morphing workspace ----
    Item {
        id: stage
        x: centerX; y: stageY; width: centerW; height: bodyH-210*u
        Workspace { anchors.fill: parent; st: win.st; uiMode: win.uiMode; sel: win.sel
            onSelect: (s) => win.sel = s; onOpenEngine: win.uiMode = "ENGINE"; onOpenFx: (t, sl) => { win.call("deskTrack", [t]); win.uiMode = "FX"; win.call("deskFxSelect", [sl]) }; onCall: (n, a) => win.call(n, a) }
    }
}
