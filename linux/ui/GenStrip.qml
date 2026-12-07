import QtQuick

// GENERATIVE controls for the selected track: DRIFT · KEEP · RETURN · LOCK · MUTATE · TRANSFORM · GENERATE · DERIVE · loops.
// `compact` = one slim bar (PLAY); otherwise the SEQ panel. Every control calls the same AppState function the iPad panel's menu walks —
// the desktop owns no musical state. The hands-on idea: DRIFT lets the machine breathe around your phrase (shown as ghost notes on the grid),
// KEEP makes what it did yours, RETURN takes you home, LOCK says what it may not touch.
Item {
    id: g
    property var st
    property var dk: st.desk
    property bool compact: false
    property string oid: ""                                      // prefix of every objectName (two workspaces each hold a bar and a panel)
    signal call(string name, var args)
    readonly property var gn: dk.gen
    readonly property bool isDrum: dk.seq.kind === "drum"
    readonly property bool isMel: dk.seq.kind === "melodic"
    readonly property color tc: Theme.track[st.track]
    readonly property var kinds: gn.kinds || []
    readonly property var loopNames: (gn.loopOptions || [0]).map(function (n) { return n === 0 ? "OFF" : n + " NOTES" })
    function act(n, extra) { g.call("deskGen", extra === undefined ? [n] : [n, extra]) }
    function setv(k, v) { g.call("deskGenSet", [k, v]) }
    function locked(bit) { return (gn.locks & (1 << bit)) !== 0 }
    readonly property bool legacy: gn.era === 0

    component Box: Rectangle {
        radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
        property string title: ""
        Text { x: 10 * Theme.u; y: 5 * Theme.u; text: parent.title; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
    }
    component Btn: KeyButton {
        dark: true; fontSize: 10 * Theme.u; height: 28 * Theme.u
    }
    component Chip: KeyButton {
        height: 26 * Theme.u; fontSize: 10 * Theme.u; tint: "#E8B04E"
    }
    component MiniSlider: Item {
        id: ms
        property real value: 0
        property color tint: Theme.brass
        signal moved(real v)
        height: 20 * Theme.u
        Rectangle { width: parent.width; height: 6 * Theme.u; radius: 3 * Theme.u; color: "#04191B"; anchors.verticalCenter: parent.verticalCenter; border.color: "#031012"
            Rectangle { width: parent.width * ms.value; height: parent.height; radius: 3 * Theme.u; color: ms.tint }
            Rectangle { x: parent.width * ms.value - width / 2; y: -4 * Theme.u; width: 10 * Theme.u; height: 14 * Theme.u; radius: 3 * Theme.u; color: Theme.creamHi; border.color: Theme.creamEdge } }
        MouseArea { anchors.fill: parent; anchors.margins: -4 * Theme.u
            onPressed: (m) => ms.moved(Math.max(0, Math.min(1, (m.x + anchors.margins) / (width + 2 * anchors.margins))))
            onPositionChanged: (m) => { if (pressed) ms.moved(Math.max(0, Math.min(1, (m.x + anchors.margins) / (width + 2 * anchors.margins)))) } }
    }

    // ============================ compact: the PLAY bar ============================
    Row {
        visible: g.compact
        anchors.verticalCenter: parent.verticalCenter; spacing: 8 * Theme.u; x: 4 * Theme.u
        Text { text: g.legacy ? "MUTATION" : "DRIFT"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
        MiniSlider { objectName: g.oid + "cgenDriftBar"; width: 120 * Theme.u; value: gn.drift / 100; tint: g.tc; anchors.verticalCenter: parent.verticalCenter; onMoved: (v) => g.setv("drift", Math.round(v * 100)) }
        Text { text: gn.drift === 0 ? "OFF" : gn.drift + "%"; color: Theme.screenInk; font.family: Theme.mono; font.pixelSize: 10.5 * Theme.u; width: 34 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
        Choice { visible: !g.legacy; width: 96 * Theme.u; height: 28 * Theme.u; fontSize: 10.5 * Theme.u; anchors.verticalCenter: parent.verticalCenter
            model: gn.tetherNames; current: gn.tether; display: gn.tetherNames[gn.tether]; caption: "TETHER"; onPicked: (i) => g.setv("tether", i) }
        Chip { width: 30 * Theme.u; text: "P"; dark: !g.locked(0); active: g.locked(0); anchors.verticalCenter: parent.verticalCenter; visible: g.isMel; onClicked: g.setv("lock", 0) }
        Chip { width: 30 * Theme.u; text: "R"; dark: !g.locked(1); active: g.locked(1); anchors.verticalCenter: parent.verticalCenter; onClicked: g.setv("lock", 1) }
        Chip { width: 30 * Theme.u; text: "V"; dark: !g.locked(2); active: g.locked(2); anchors.verticalCenter: parent.verticalCenter; onClicked: g.setv("lock", 2) }
        Btn { objectName: g.oid + "cgenMutate"; width: 66 * Theme.u; text: "MUTATE"; anchors.verticalCenter: parent.verticalCenter; onClicked: g.act("mutate") }
        Btn { objectName: g.oid + "cgenKeep"; width: 54 * Theme.u; text: "KEEP"; anchors.verticalCenter: parent.verticalCenter; onClicked: g.act("keep") }
        Btn { objectName: g.oid + "cgenReturn"; width: 66 * Theme.u; text: "RETURN"; anchors.verticalCenter: parent.verticalCenter; onClicked: g.act("return") }
        Btn { objectName: g.oid + "cgenUndo"; width: 60 * Theme.u; text: gn.undoDepth > 1 ? "UNDO " + gn.undoDepth : "UNDO"; dark: true; active: false; opacity: dk.hasUndo ? 1 : 0.45; anchors.verticalCenter: parent.verticalCenter; onClicked: g.act("undo") }
        Btn { objectName: g.oid + "cgenGenerate"; width: 84 * Theme.u; text: "GENERATE"; anchors.verticalCenter: parent.verticalCenter; onClicked: g.act("generate") }
    }

    // ============================ full: the SEQ panel ============================
    Item {
        visible: !g.compact
        anchors.fill: parent
        readonly property real h1: height - 50 * Theme.u
        // ---- DRIFT ----
        Box { id: bDrift; x: 0; y: 0; width: 176 * Theme.u; height: parent.h1; title: g.legacy ? "MUTATION · LEGACY" : "DRIFT"
            Knob { objectName: g.oid + "genDrift"; x: 12 * Theme.u; y: 18 * Theme.u; dial: 42 * Theme.u; label: g.legacy ? "MUTATION" : "DRIFT"; tint: g.tc
                value: gn.drift / 100; readout: gn.drift === 0 ? "OFF" : gn.drift + "%"; defaultValue: 0
                onMoved: (v) => g.setv("drift", Math.round(v * 100)) }
            Column { x: 74 * Theme.u; y: 24 * Theme.u; spacing: 6 * Theme.u
                Choice { visible: !g.legacy; width: 92 * Theme.u; height: 30 * Theme.u; fontSize: 10.5 * Theme.u; caption: "TETHER"; model: gn.tetherNames; current: gn.tether
                    display: gn.tetherNames[gn.tether]; onPicked: (i) => g.setv("tether", i) }
                Btn { visible: g.legacy; objectName: g.oid + "genEra"; width: 92 * Theme.u; height: 40 * Theme.u; fontSize: 8.5 * Theme.u; text: "OLD MUTATION\n→ USE DRIFT"; onClicked: g.setv("era", 1) }
            }
        }
        // ---- KEEP · RETURN · LOCK ----
        Box { id: bCur; x: bDrift.width + 8 * Theme.u; y: 0; width: 214 * Theme.u; height: parent.h1; title: "KEEP  ·  RETURN  ·  LOCK"
            Row { x: 10 * Theme.u; y: 24 * Theme.u; spacing: 5 * Theme.u
                Chip { objectName: g.oid + "genLockP"; visible: g.isMel; width: 62 * Theme.u; text: "PITCH"; dark: !g.locked(0); active: g.locked(0); onClicked: g.setv("lock", 0) }
                Chip { objectName: g.oid + "genLockR"; width: 62 * Theme.u; text: "RHYTHM"; dark: !g.locked(1); active: g.locked(1); onClicked: g.setv("lock", 1) }
                Chip { objectName: g.oid + "genLockV"; width: 62 * Theme.u; text: "VELOCITY"; dark: !g.locked(2); active: g.locked(2); onClicked: g.setv("lock", 2) }
            }
            Row { x: 10 * Theme.u; y: 58 * Theme.u; spacing: 5 * Theme.u
                Btn { objectName: g.oid + "genKeep"; width: 62 * Theme.u; text: "KEEP"; onClicked: g.act("keep") }
                Btn { objectName: g.oid + "genReturn"; width: 62 * Theme.u; text: "RETURN"; onClicked: g.act("return") }
                Btn { objectName: g.oid + "genUndo"; width: 62 * Theme.u; text: gn.undoDepth > 1 ? "UNDO " + gn.undoDepth : "UNDO"; opacity: dk.hasUndo ? 1 : 0.45; onClicked: g.act("undo") }
            }
        }
        // ---- TRANSFORM ----
        Box { id: bTr; x: bCur.x + bCur.width + 8 * Theme.u; y: 0; width: 252 * Theme.u; height: parent.h1; title: "TRANSFORM  ·  PITCH"
            Grid { x: 10 * Theme.u; y: 22 * Theme.u; columns: 4; spacing: 5 * Theme.u
                Btn { objectName: g.oid + "genRotL"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "◂ ROT"; onClicked: g.act("rotateL") }
                Btn { objectName: g.oid + "genRotR"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "ROT ▸"; onClicked: g.act("rotateR") }
                Btn { objectName: g.oid + "genReverse"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "REVERSE"; onClicked: g.act("reverse") }
                Btn { objectName: g.oid + "genInvert"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "INVERT"; opacity: g.isMel ? 1 : 0.4; onClicked: g.act("invert") }
                Btn { objectName: g.oid + "genThin"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "THIN"; onClicked: g.act("thin") }
                Btn { objectName: g.oid + "genFill"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "FILL"; onClicked: g.act("fill") }
                Btn { objectName: g.oid + "genChaos"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "CHAOS"; onClicked: g.act("chaos") }
                Btn { objectName: g.oid + "genMutateBtn"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "MUTATE"; onClicked: g.act("mutate") }
                // pitch: move the whole pattern a half step or an octave (melodic tracks)
                Btn { objectName: g.oid + "genSemiDown"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "♭ −1 ST"; opacity: g.isMel ? 1 : 0.4; onClicked: g.act("semiDown") }
                Btn { objectName: g.oid + "genSemiUp"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "♯ +1 ST"; opacity: g.isMel ? 1 : 0.4; onClicked: g.act("semiUp") }
                Btn { objectName: g.oid + "genOctDown"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "8VE ▼"; opacity: g.isMel ? 1 : 0.4; onClicked: g.act("octDown") }
                Btn { objectName: g.oid + "genOctUp"; width: 54 * Theme.u; fontSize: 9 * Theme.u; text: "8VE ▲"; opacity: g.isMel ? 1 : 0.4; onClicked: g.act("octUp") }
            }
        }
        // ---- GENERATE ----
        Box { id: bGen; x: bTr.x + bTr.width + 8 * Theme.u; y: 0; width: parent.width - x; height: parent.h1; title: "GENERATE · ROLL " + (gn.roll + 1)
            Btn { objectName: g.oid + "genGenerateBtn"; x: 10 * Theme.u; y: 24 * Theme.u; width: 104 * Theme.u; height: 34 * Theme.u; text: "GENERATE"; fontSize: 11.5 * Theme.u; onClicked: g.act("generate") }
            Btn { visible: g.isMel; objectName: g.oid + "genRole"; x: 10 * Theme.u; y: 64 * Theme.u; width: 104 * Theme.u; text: gn.role === 0 ? "ROLE: AUTO" : "ROLE: " + ["", "BASS", "MELODY"][gn.role]
                fontSize: 9.5 * Theme.u; onClicked: g.setv("role", (gn.role + 1) % 3) }
            Knob { x: 124 * Theme.u; y: 20 * Theme.u; dial: 36 * Theme.u; label: g.isDrum ? "SYNC" : "COMPLEX"; tint: g.tc; value: (g.isDrum ? gn.sync : gn.complexity) / 100
                readout: (g.isDrum ? gn.sync : gn.complexity) + "%"; defaultValue: 0.5; onMoved: (v) => g.setv(g.isDrum ? "sync" : "complexity", Math.round(v * 100)) }
            Knob { x: 176 * Theme.u; y: 20 * Theme.u; dial: 36 * Theme.u; label: "DENSITY"; tint: g.tc; value: gn.density / 100; readout: gn.density + "%"; defaultValue: 0.6
                onMoved: (v) => g.setv("density", Math.round(v * 100)) }
        }
        // ---- DERIVE · dimensions · relate ----
        Box { x: 0; y: parent.h1 + 5 * Theme.u; width: parent.width; height: parent.height - y; title: ""
            Row { x: 8 * Theme.u; anchors.verticalCenter: parent.verticalCenter; spacing: 5 * Theme.u
                Btn { visible: !g.isDrum; objectName: g.oid + "genDerive"; width: 92 * Theme.u; text: gn.derive ? "DERIVE ▸" : "DERIVE VOICE"; onClicked: g.act("derive") }
                Repeater { model: g.isDrum ? [] : g.kinds
                    Chip { width: 50 * Theme.u; text: modelData; fontSize: 8.5 * Theme.u; tint: g.tc; dark: !(gn.derive && gn.derive.kind === index); active: !!(gn.derive && gn.derive.kind === index)
                        onClicked: g.act("derive", index) } }
                Btn { visible: !g.isDrum && !!gn.derive; width: 26 * Theme.u; text: "◂"; onClicked: g.act("deriveNudge", -1) }
                Btn { visible: !g.isDrum && !!gn.derive; width: 26 * Theme.u; text: "▸"; onClicked: g.act("deriveNudge", 1) }
                // the derived voice's own register: −3 … +3 octaves. It belongs to the relationship (the voice keeps following its source,
                // the source is never rewritten); a voice edited by hand is authored material and has no OCTAVE of its own to set.
                Choice { visible: !g.isDrum; enabled: !!gn.derive; opacity: gn.derive ? 1 : 0.4; objectName: g.oid + "genDeriveOct"; width: 88 * Theme.u; height: 28 * Theme.u; fontSize: 10 * Theme.u; caption: "OCTAVE"
                    model: ["−3", "−2", "−1", "0", "+1", "+2", "+3"]; current: gn.derive ? gn.derive.octave + 3 : 3
                    display: gn.derive ? (gn.derive.octave > 0 ? "+" + gn.derive.octave : (gn.derive.octave < 0 ? "−" + (-gn.derive.octave) : "0")) : "0"
                    onPicked: (i) => g.act("deriveOctave", i - 3) }
                
                Choice { visible: g.isMel; objectName: g.oid + "genPitchLoop"; width: 96 * Theme.u; height: 28 * Theme.u; fontSize: 10 * Theme.u; caption: "PITCH LOOP"; model: g.loopNames
                    current: Math.max(0, (gn.loopOptions || [0]).indexOf(gn.pitchLoop)); display: gn.pitchLoop === 0 ? "OFF" : gn.pitchLoop + " NOTES"
                    onPicked: (i) => g.setv("pitchLoop", gn.loopOptions[i]) }
                Choice { visible: g.isMel; objectName: g.oid + "genAccentLoop"; width: 100 * Theme.u; height: 28 * Theme.u; fontSize: 10 * Theme.u; caption: "ACCENT LOOP"; model: g.loopNames
                    current: Math.max(0, (gn.loopOptions || [0]).indexOf(gn.accentLoop)); display: gn.accentLoop === 0 ? "OFF" : gn.accentLoop + " NOTES"
                    onPicked: (i) => g.setv("accentLoop", gn.loopOptions[i]) }
                Btn { visible: g.isMel; objectName: g.oid + "genBassKick"; width: 88 * Theme.u; text: "BASS ← KICK"; onClicked: g.act("bassFromKick") }
                Btn { visible: g.isMel; objectName: g.oid + "genRoom"; width: 88 * Theme.u; text: "LEAVE ROOM"; onClicked: g.act("leaveRoom") }
                Btn { visible: g.isDrum; objectName: g.oid + "genAnswer"; width: 110 * Theme.u; text: "ANSWER RESTS"; onClicked: g.act("answerRests") }
            }
        }
    }
}
