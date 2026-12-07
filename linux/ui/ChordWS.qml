import QtQuick

// PLAY and SEQ share this surface for a chord track. PLAY: compact chord sequencer over the original discovery-climb pads (4 rows × 7 chords + modifier column) with the
// track's chord settings beside them. SEQ: the sequencer grows over the pads; chord editing takes their place.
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
    property int newHold: 2
    readonly property var cs: dk.chordSet
    readonly property real bottomH: 168 * Theme.u
    Well {
        id: well
        anchors.fill: parent
        WorkHeader { id: hdr; x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; st: ws.st; mode: ws.uiMode
            onCall: (n, a) => ws.call(n, a); onOpenEngine: ws.openEngine() }
        readonly property real avail: height - (hdr.y + hdr.height + 2 * Theme.u) - 10 * Theme.u
        ChordRoll { id: roll; x: 12 * Theme.u; y: hdr.y + hdr.height + 2 * Theme.u; width: parent.width - 24 * Theme.u
            height: well.avail * (0.47 * (1 - ws.expand)) + (well.avail - ws.bottomH - 10 * Theme.u) * ws.expand
            newHold: ws.newHold
            st: ws.st; sel: ws.sel; onSelect: (s) => ws.select(s); onCall: (n, a) => ws.call(n, a) }
        // the progression is the chord track's phrase: ROTATE / REVERSE it, or DERIVE an accompaniment voice that takes its rhythm from the chords
        Row {
            id: genRow; objectName: "chordGenBar"
            x: 12 * Theme.u; y: roll.y + roll.height + 4 * Theme.u; height: 30 * Theme.u; spacing: 6 * Theme.u
            opacity: Math.max(0, 1 - ws.expand * 2.2); visible: opacity > 0.01
            Text { text: "PROGRESSION"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            KeyButton { width: 78 * Theme.u; height: 28 * Theme.u; dark: true; fontSize: 10 * Theme.u; text: "◂ ROTATE"; onClicked: ws.call("deskGen", ["rotateL"]) }
            KeyButton { width: 78 * Theme.u; height: 28 * Theme.u; dark: true; fontSize: 10 * Theme.u; text: "ROTATE ▸"; onClicked: ws.call("deskGen", ["rotateR"]) }
            KeyButton { width: 78 * Theme.u; height: 28 * Theme.u; dark: true; fontSize: 10 * Theme.u; text: "REVERSE"; onClicked: ws.call("deskGen", ["reverse"]) }
            KeyButton { objectName: "chordDerive"; width: 150 * Theme.u; height: 28 * Theme.u; dark: true; fontSize: 10 * Theme.u; text: "DERIVE ACCOMPANIMENT"; onClicked: ws.call("deskGen", ["derive"]) }
            KeyButton { width: 60 * Theme.u; height: 28 * Theme.u; dark: true; fontSize: 10 * Theme.u; text: "UNDO"; opacity: dk.hasUndo ? 1 : 0.45; onClicked: ws.call("deskGen", ["undo"]) }
        }
        Item {
            id: zone
            x: 12 * Theme.u; y: genRow.y + genRow.height * (1 - ws.expand) + 6 * Theme.u; width: parent.width - 24 * Theme.u; height: Math.max(0, parent.height - y - 10 * Theme.u)
            opacity: Math.max(0, 1 - ws.expand * 2.2); visible: opacity > 0.01
            Item {
                id: pads
                width: zone.width - 214 * Theme.u; height: zone.height
                readonly property real gap: (Theme.studio && Theme.padStyle !== "classic" ? 2.5 : 7) * Theme.u
                readonly property real headH: 22 * Theme.u
                readonly property real pw: (width - 7 * gap) / 8
                readonly property real ph: (Math.max(1, height - headH) - 3 * gap) / 4
                readonly property var rows: dk.perf.rows || []
                // the original chord well's grammar: tap = audition, SHIFT+tap = commit, SHIFT+row 0 = reset the climb
                Text { x: 2 * Theme.u; y: 2 * Theme.u; width: parent.width - 150 * Theme.u; elide: Text.ElideRight
                    text: "TAP = AUDITION  ·  SHIFT+TAP = COMMIT  ·  SHIFT+ROW 0 = RESET  ·  SHIFT+TOP = STEP BACK"
                    color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
                Row { x: parent.width - width; y: 0; spacing: 4 * Theme.u
                    KeyButton { objectName: "climbDown"; width: 26 * Theme.u; height: 19 * Theme.u; dark: true; text: "▼"; fontSize: 9 * Theme.u; tint: Theme.brass
                        onClicked: ws.call("deskPage", [Math.max(0, dk.perf.window - 1)]) }
                    KeyButton { objectName: "climbUp"; width: 26 * Theme.u; height: 19 * Theme.u; dark: true; text: "▲"; fontSize: 9 * Theme.u; tint: Theme.brass
                        onClicked: ws.call("deskPage", [Math.min(2, dk.perf.window + 1)]) }
                    KeyButton { objectName: "climbShift"; width: 54 * Theme.u; height: 19 * Theme.u; dark: !dk.perf.shift; active: dk.perf.shift; text: "SHIFT"; fontSize: 9.5 * Theme.u; tint: Theme.brass
                        onClicked: ws.call("shift", [!dk.perf.shift]) }
                }
                Repeater {
                    model: 32
                    PadTile {
                        objectName: "chordPad" + index
                        readonly property int dr: Math.floor(index / 8)
                        readonly property int c: index % 8
                        readonly property var row: pads.rows[dr] || ({ r: 0, cells: [] })
                        readonly property var info: row.cells[c] || ({ kind: "empty" })
                        readonly property bool isMod: info.kind === "mod"
                        readonly property bool empty: info.kind === "empty"
                        readonly property var modTint: ({ "7th": Theme.track[2], "sus4": Theme.track[3], "add9": Theme.track[4], "Inv1": Theme.track[7] })
                        x: c * (pads.pw + pads.gap); y: pads.headH + dr * (pads.ph + pads.gap); width: pads.pw; height: pads.ph
                        tint: isMod ? Theme.chordRow[[1, 0, 3, 2][dr]] : Theme.chordRow[dr]; litOverride: [isMod ? 4 : 3, isMod ? 3 : 4, isMod ? 7 : 6, isMod ? 6 : 7][dr]; restLum: isMod ? 0.9 : 0     // rows: mint · aqua · lavender · pink. Variation pads are always lit, in the partner colour of their row: green↔blue, pink↔purple
                        dim: empty || (!isMod && info.kind === "sug")
                        label: info.label || ""; sub: info.kind === "sug" ? "→ " + info.sub : ""
                        labelSize: (isMod ? 12 : 14) * Theme.u
                        accent: isMod ? false : info.hl === true
                        glow: isMod && info.on === true
                        onDown: {
                            if (empty) return
                            if (isMod) ws.call("padDown", [["mod", info.id]])
                            else ws.call("padDown", [["chord", row.r, c]])
                        }
                        onUp: if (!empty && !isMod) ws.call("padUp", [["chord", row.r, c]])
                    }
                }
            }
            Rectangle {
                x: pads.width + 8 * Theme.u; width: zone.width - x; height: zone.height
                radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
                Text { x: 10 * Theme.u; y: 7 * Theme.u; text: "CHORD SETTINGS"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
                Column {
                    x: 10 * Theme.u; y: 28 * Theme.u; width: parent.width - 20 * Theme.u; spacing: 7 * Theme.u
                    Choice { width: parent.width; height: 30 * Theme.u; caption: "SCALE"; fontSize: 11 * Theme.u; model: dk.scales; current: Math.max(0, dk.scales.indexOf(dk.scale))
                        onPicked: (i) => ws.call("deskScale", [dk.root, dk.scales[i]]) }
                    Text { text: "VOICING"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
                    Row { spacing: 4 * Theme.u
                        KeyButton { width: (parent.parent.width - 4 * Theme.u) / 2; height: 26 * Theme.u; dark: ws.cs.voiceLead; active: !ws.cs.voiceLead; text: "ROOT"; fontSize: 10 * Theme.u; tint: Theme.brass; onClicked: ws.call("deskEngineSlot", [5, 0]) }
                        KeyButton { width: (parent.parent.width - 4 * Theme.u) / 2; height: 26 * Theme.u; dark: !ws.cs.voiceLead; active: ws.cs.voiceLead; text: "SMOOTH"; fontSize: 10 * Theme.u; tint: Theme.brass; onClicked: ws.call("deskEngineSlot", [5, 100]) }
                    }
                    Text { text: "GATE"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
                    Row { spacing: 4 * Theme.u
                        KeyButton { width: (parent.parent.width - 4 * Theme.u) / 2; height: 26 * Theme.u; dark: ws.cs.sustain; active: !ws.cs.sustain; text: "STAB"; fontSize: 10 * Theme.u; tint: Theme.brass; onClicked: ws.call("deskEngineSlot", [6, 0]) }
                        KeyButton { width: (parent.parent.width - 4 * Theme.u) / 2; height: 26 * Theme.u; dark: !ws.cs.sustain; active: ws.cs.sustain; text: "HOLD"; fontSize: 10 * Theme.u; tint: Theme.brass; onClicked: ws.call("deskEngineSlot", [6, 100]) }
                    }
                    Row { spacing: 8 * Theme.u
                        Knob { instrument: true; width: 50 * Theme.u; dial: 34 * Theme.u; label: "STRUM"; tint: Theme.track[st.track]; value: ws.cs.strum / 100; readout: ws.cs.strum === 0 ? "OFF" : ws.cs.strum; defaultValue: 0
                            onMoved: (v) => ws.call("deskEngineSlot", [7, v * 100]) }
                        Item { width: parent.parent.width - 62 * Theme.u; height: 60 * Theme.u
                            Choice { width: parent.width; height: 30 * Theme.u; caption: "STRUM →"; fontSize: 10.5 * Theme.u
                                model: dk.strumDests.map(function (d) { return d < 0 ? "SELF" : "TRACK " + (d + 1) }); current: Math.max(0, dk.strumDests.indexOf(ws.cs.dest))
                                onPicked: (i) => ws.call("deskEngineSlot", [2, (i + 0.5) / dk.strumDests.length * 100]) } }
                    }
                }
            }
        }
        Item {
            id: seqBottom
            x: 12 * Theme.u; width: parent.width - 24 * Theme.u; height: ws.bottomH; y: parent.height - height - 10 * Theme.u
            opacity: Math.max(0, ws.expand * 2.2 - 1.2); visible: opacity > 0.01
            ChordEditPanel { anchors.fill: parent; st: ws.st; sel: ws.sel; newHold: ws.newHold
                onCall: (n, a) => ws.call(n, a); onSelect: (s) => ws.select(s); onSetNewHold: (n) => ws.newHold = n }
        }
    }
}
