import QtQuick

// PLAY and SEQ share this surface for a melodic track. PLAY: compact 8×16 sequencer over 4×8 pads.
// SEQ: the sequencer grows into the pad area (full pitch range, scale tones or chromatic) and the
// pads give way to the note/scale/quantize controls. `expand` animates 0 (PLAY) → 1 (SEQ).
Item {
    id: ws
    property var st
    property var dk: st.desk
    property string uiMode: "PLAY"
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    signal openEngine()
    property real expand: uiMode === "SEQ" ? 1 : 0
    Behavior on expand { NumberAnimation { duration: 230; easing.type: Easing.InOutCubic } }
    property int newLen: 0
    property real newVel: 0.7
    property bool genOpen: false                                  // SEQ: the GENERATIVE panel instead of the note-edit strip
    readonly property color tc: Theme.track[st.track]
    readonly property real bottomH: 178 * Theme.u

    Well {
        id: well
        anchors.fill: parent
        WorkHeader { id: hdr; x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; st: ws.st; mode: ws.uiMode
            genOpen: ws.genOpen; onToggleGen: ws.genOpen = !ws.genOpen
            onCall: (n, a) => ws.call(n, a); onOpenEngine: ws.openEngine() }
        readonly property real avail: height - (hdr.y + hdr.height + 2 * Theme.u) - 10 * Theme.u
        MelodicRoll { id: roll; compact: ws.expand < 0.5
            x: 12 * Theme.u; y: hdr.y + hdr.height + 2 * Theme.u; width: parent.width - 24 * Theme.u
            height: well.avail * (0.50 * (1 - ws.expand)) + (well.avail - ws.bottomH - 10 * Theme.u) * ws.expand
            newLen: ws.newLen; newVel: ws.newVel
            st: ws.st; sel: ws.sel; onSelect: (s) => ws.select(s); onCall: (n, a) => ws.call(n, a) }

        // ---- PLAY: the slim generative bar (DRIFT · LOCK · MUTATE · KEEP · RETURN · UNDO · GENERATE) ----
        GenStrip {
            id: genBar; compact: true; oid: "m"; objectName: "mgenBar"
            x: 12 * Theme.u; y: roll.y + roll.height + 4 * Theme.u; width: parent.width - 24 * Theme.u; height: 34 * Theme.u
            st: ws.st; onCall: (n, a) => ws.call(n, a)
            opacity: Math.max(0, 1 - ws.expand * 2.2); visible: opacity > 0.01
        }
        // ---- PLAY: performance pads ----
        Item {
            id: padArea
            x: 12 * Theme.u; y: genBar.y + genBar.height + 6 * Theme.u; width: parent.width - 24 * Theme.u
            height: Math.max(0, parent.height - y - 10 * Theme.u)
            opacity: Math.max(0, 1 - ws.expand * 2.2); visible: opacity > 0.01
            readonly property real gap: (Theme.studio && Theme.padStyle !== "classic" ? 5 : 7) * Theme.u
            readonly property real pw: (width - 7 * gap) / 8
            readonly property real ph: (Math.max(1, height) - 3 * gap) / 4
            Repeater {
                model: 32
                PadTile {
                    objectName: "melPad" + index
                    readonly property int r: Math.floor(index / 8)
                    readonly property int c: index % 8
                    readonly property var info: (dk.perf.rows && dk.perf.rows[r]) ? dk.perf.rows[r][c] : ({ name: "", root: false, "in": true })
                    x: c * (padArea.pw + padArea.gap); y: r * (padArea.ph + padArea.gap); width: padArea.pw; height: padArea.ph
                    tint: ws.tc; label: info.name; labelSize: Math.max(10, 15 * Theme.u); dim: info["in"] === false; accent: info.root === true
                    sub: info.root === true ? "root" : ""
                    onDown: ws.call("padDown", [["mel", r, c]])
                    onUp: ws.call("padUp", [["mel", r, c]])
                }
            }
        }

        // ---- SEQ: detail controls ----
        Item {
            id: seqBottom
            x: 12 * Theme.u; width: parent.width - 24 * Theme.u; height: ws.bottomH
            y: parent.height - height - 10 * Theme.u
            opacity: Math.max(0, ws.expand * 2.2 - 1.2); visible: opacity > 0.01
            Item {
                id: bar
                visible: !ws.genOpen
                width: parent.width; height: 34 * Theme.u
                Row { spacing: 10 * Theme.u; anchors.verticalCenter: parent.verticalCenter
                    Text { text: "NEW NOTE"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                    Choice { width: 118 * Theme.u; height: 28 * Theme.u; fontSize: 11 * Theme.u; caption: "LENGTH"
                        model: ["AUTO (rings out)", "1 STEP", "2 STEPS", "3 STEPS", "4 STEPS", "6 STEPS", "8 STEPS", "16 STEPS"]
                        display: ws.newLen === 0 ? "AUTO" : ws.newLen + " STEP" + (ws.newLen > 1 ? "S" : "")
                        current: [0, 1, 2, 3, 4, 6, 8, 16].indexOf(ws.newLen)
                        onPicked: (i) => ws.newLen = [0, 1, 2, 3, 4, 6, 8, 16][i] }
                    Text { text: "VEL"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                    Rectangle { width: 110 * Theme.u; height: 6 * Theme.u; radius: 3 * Theme.u; color: "#04191B"; anchors.verticalCenter: parent.verticalCenter; border.color: "#031012"
                        Rectangle { width: parent.width * ws.newVel; height: parent.height; radius: 3 * Theme.u; color: Theme.track[st.track] }
                        Rectangle { x: parent.width * ws.newVel - width / 2; y: -4 * Theme.u; width: 10 * Theme.u; height: 14 * Theme.u; radius: 3 * Theme.u; color: Theme.creamHi; border.color: Theme.creamEdge }
                        MouseArea { anchors.fill: parent; anchors.margins: -8 * Theme.u; onPressed: (m) => ws.newVel = Math.max(0.05, Math.min(1, (m.x - anchors.margins * -1) / (width - 2 * anchors.margins * -1)))
                            onPositionChanged: (m) => { if (pressed) ws.newVel = Math.max(0.05, Math.min(1, (m.x + anchors.margins) / (width + 2 * anchors.margins))) } } }
                    Text { text: Math.round(ws.newVel * 100) + "%"; color: Theme.screenInk; font.family: Theme.mono; font.pixelSize: 10.5 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                }
                Text { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: "click = new note · drag = move · edge = length · Ctrl/Alt = fine · Shift+click = pick pitch · right-click = delete"
                    color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
            }
            MelodicEditPanel { objectName: "melEdit"; visible: !ws.genOpen; y: bar.height + 6 * Theme.u; width: parent.width; height: parent.height - y
                st: ws.st; sel: ws.sel; onCall: (n, a) => ws.call(n, a); onSelect: (s) => ws.select(s) }
            GenStrip { objectName: "mgenPanel"; oid: "mp"; visible: ws.genOpen; anchors.fill: parent; compact: false; st: ws.st; onCall: (n, a) => ws.call(n, a) }
        }
    }
}
