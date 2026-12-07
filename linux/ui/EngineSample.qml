import QtQuick

// SAMPLER engine (SMPL): one sampler, five ways in. The tabs are the encoder banks — SAMPLE (region, root, loop) · VOICE (envelope, tune, read) ·
// MULTI (zones) · CAPTURE (input / web-app / system / resample → library) · AUTO (auto-sample a synth into a multisample). Every knob is a real slot of
// its page, so the hardware encoders and this panel always agree. Loops, zones and capture state come from the instrument (`ei.smpl`).
Item {
    id: es
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    property string view: "SAMPLE"
    readonly property var sm: ei.smpl || null
    readonly property var wf: sm ? sm.workflow : null
    readonly property var au: wf ? wf.auto : null
    readonly property var info: sm && sm.info ? sm.info : null
    readonly property var meters: panel.meters
    readonly property real gap: 8 * Theme.u
    readonly property var views: sm ? ["SAMPLE", "VOICE", "MULTI", "CAPTURE", "AUTO"] : ["SAMPLE"]
    function smp() { var a = []; for (var i = 0; i < arguments.length; i++) a.push(arguments[i]); es.call("smp", a) }
    function noteName(m) { return ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][m % 12] + (Math.floor(m / 12) - 1) }
    onViewChanged: if (view === "CAPTURE" && wf && wf.kind !== 3) es.smp("capRefresh")

    // ---- tabs ----
    Row { id: tabs; x: 0; y: 0; height: 28 * Theme.u; spacing: 6 * Theme.u
        Repeater { model: es.views
            KeyButton { objectName: "smpTab-" + modelData; width: 92 * Theme.u; height: tabs.height; dark: es.view !== modelData; active: !!(es.view === modelData); tint: Theme.brass
                text: modelData; fontSize: 10.5 * Theme.u; onClicked: es.view = modelData } }
        Text { anchors.verticalCenter: parent.verticalCenter; leftPadding: 8 * Theme.u; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u
            text: es.info ? (ei.sampleName + "  ·  " + (ei.sampleSeconds || 0).toFixed(2) + " s  ·  " + (es.info.stereo ? "STEREO" : "MONO") + "  ·  ROOT " + es.noteName(es.info.root)
                  + (es.info.rootDetected ? " (DETECTED)" : "") + "  ·  " + String(es.info.origin).toUpperCase() + (es.info.missing ? "  ·  FILE MISSING" : "")) : "no sample assigned — LOAD, CAPTURE or AUTO SAMPLE" }
    }

    // ---- main visual ----
    Card { painted: true; accent: Theme.enamelCoral; id: vis; title: es.view === "MULTI" ? "ZONES  ·  KEYS × VELOCITY" : es.view === "CAPTURE" ? "CAPTURE" : es.view === "AUTO" ? "AUTO SAMPLE" : "SAMPLE"
        x: 0; y: tabs.height + es.gap; width: parent.width; height: (parent.height - tabs.height - 2 * es.gap) * 0.50

        // CAPTURE / AUTO read as lit screen text, so they sit on a dark screen like every other display
        Rectangle { visible: es.view === "CAPTURE" || es.view === "AUTO"; anchors.fill: parent; anchors.margins: 2 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u }
        // SAMPLE / VOICE
        Item { visible: es.view === "SAMPLE" || es.view === "VOICE"; anchors.fill: parent
            SampleWave { id: wave; x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 44 * Theme.u; interactive: false
                wave: ei.wave || []; trim: ei.trim || [0, 1]; loop: es.sm && es.sm.loop ? es.sm.loop : [0, 0, 0, 0]; tint: Theme.track[4]; region: Theme.track[1] }
            Row { x: 8 * Theme.u; y: wave.height + 6 * Theme.u; spacing: 6 * Theme.u
                KeyButton { objectName: "smpLoad"; width: 84 * Theme.u; height: 28 * Theme.u; dark: true; text: ei.hasSample ? "REPLACE" : "LOAD"; fontSize: 10.5 * Theme.u; onClicked: es.call("soundBtn", ["load"]) }
                KeyButton { width: 70 * Theme.u; height: 28 * Theme.u; dark: true; text: "● REC"; fontSize: 10.5 * Theme.u; onClicked: es.call("soundBtn", ["rec"]) }
                KeyButton { width: 70 * Theme.u; height: 28 * Theme.u; dark: true; text: "▶ AUD"; fontSize: 10.5 * Theme.u; onClicked: es.call("soundBtn", ["aud"]) }
                KeyButton { objectName: "smpClear"; visible: ei.hasSample; width: 72 * Theme.u; height: 28 * Theme.u; dark: true; text: "✕ CLEAR"; fontSize: 10.5 * Theme.u; onClicked: es.call("soundBtn", ["clear"]) }
                KeyButton { objectName: "smpAutoTrim"; visible: es.sm !== null; width: 96 * Theme.u; height: 28 * Theme.u; dark: true; text: "AUTO TRIM"; fontSize: 10 * Theme.u; onClicked: es.smp("autoTrim") }
                KeyButton { objectName: "smpReverse"; visible: es.info !== null; width: 84 * Theme.u; height: 28 * Theme.u; dark: !(es.info && es.info.reverse); active: !!(es.info && es.info.reverse); tint: Theme.brass
                    text: "REVERSE"; fontSize: 10 * Theme.u; onClicked: es.smp("sample", "reverse", es.info && es.info.reverse ? 0 : 1) }
                KeyButton { objectName: "smpLoop"; visible: es.info !== null; width: 96 * Theme.u; height: 28 * Theme.u; dark: !(es.sm && es.sm.loop && es.sm.loop[0] > 0); active: !!(es.sm && es.sm.loop && es.sm.loop[0] > 0); tint: Theme.brass
                    text: "LOOP " + (es.sm && es.sm.loop ? ["OFF", "FWD", "PING"][es.sm.loop[0]] : "OFF"); fontSize: 10 * Theme.u
                    onClicked: es.smp("sample", "loopMode", es.sm && es.sm.loop ? (es.sm.loop[0] + 1) % 3 : 1) }
            }
        }
        // MULTI
        Item { visible: es.view === "MULTI"; anchors.fill: parent
            ZoneMap { id: zmap; x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 44 * Theme.u
                zones: es.sm ? es.sm.zones : []; selected: es.sm ? es.sm.selectedZone : 0; onPick: (i) => es.smp("zoneSelect", i) }
            Row { x: 8 * Theme.u; y: zmap.height + 6 * Theme.u; spacing: 6 * Theme.u
                KeyButton { objectName: "zoneAdd"; width: 96 * Theme.u; height: 28 * Theme.u; dark: true; text: "+ ADD ZONE"; fontSize: 10.5 * Theme.u; onClicked: es.smp("zoneAdd") }
                KeyButton { objectName: "zoneRemove"; width: 96 * Theme.u; height: 28 * Theme.u; dark: true; text: "− REMOVE"; fontSize: 10.5 * Theme.u; onClicked: es.smp("zoneRemove", es.sm ? es.sm.selectedZone : 0) }
                KeyButton { objectName: "zoneAutoMap"; width: 96 * Theme.u; height: 28 * Theme.u; dark: true; text: "AUTO MAP"; fontSize: 10.5 * Theme.u; onClicked: es.smp("zoneAutoMap") }
                Text { anchors.verticalCenter: parent.verticalCenter; leftPadding: 8 * Theme.u; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u
                    text: es.sm && es.sm.zones.length ? es.sm.zones.length + " ZONES  ·  nearest root wins, a key between two roots takes the lower" : "" }
            }
        }
        // CAPTURE
        Item { visible: es.view === "CAPTURE" && es.wf !== null; anchors.fill: parent
            Column { id: capLeft; x: 8 * Theme.u; width: 150 * Theme.u; spacing: 4 * Theme.u
                Repeater { model: es.wf ? es.wf.kinds : []
                    KeyButton { objectName: "capKind" + index; width: capLeft.width; height: 28 * Theme.u; dark: !(es.wf && es.wf.kind === index); active: !!(es.wf && es.wf.kind === index); tint: Theme.brass
                        text: modelData; fontSize: 10.5 * Theme.u; onClicked: es.smp("capKind", index) } }
            }
            // sources
            Item { id: srcBox; x: capLeft.x + capLeft.width + 10 * Theme.u; width: parent.width * 0.42; height: parent.height - 16 * Theme.u; clip: true
                Text { visible: es.wf && es.wf.kind === 3; text: "RESAMPLE taps Polyharmonicon's own output:\nTAP encoder = MASTER or one track (post-FX)."; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                Text { visible: es.wf && es.wf.kind !== 3 && es.wf.sources.length === 0; text: es.wf && es.wf.kind === 1 ? "no application is playing audio\n(start the video / music, then REFRESH)" : "no source found"; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                ListView { id: srcList; anchors.fill: parent; visible: es.wf && es.wf.kind !== 3; model: es.wf ? es.wf.sources : []; spacing: 2 * Theme.u; interactive: contentHeight > height
                    delegate: KeyButton { objectName: "capSrc" + index; width: srcList.width; height: 26 * Theme.u; dark: !(es.wf && es.wf.selected === index); active: !!(es.wf && es.wf.selected === index); tint: Theme.brass
                        text: modelData.label + (modelData.detail && modelData.kind !== 1 ? "  ·  " + modelData.detail : ""); fontSize: 9.5 * Theme.u; onClicked: es.smp("capSource", index) } }
            }
            // meters + transport
            Item { x: srcBox.x + srcBox.width + 12 * Theme.u; width: parent.width - x - 8 * Theme.u; height: parent.height - 16 * Theme.u
                Row { spacing: 6 * Theme.u; height: 22 * Theme.u
                    Rectangle { width: 12 * Theme.u; height: 12 * Theme.u; radius: width / 2; anchors.verticalCenter: parent.verticalCenter
                        color: !es.wf ? "#333" : es.wf.statusCode === 2 ? "#5FD08C" : es.wf.statusCode === 3 ? "#E3B94E" : es.wf.statusCode === 1 ? "#6EA8E0" : es.wf.statusCode === 4 ? Theme.recRed : "#3A4A48" }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: es.wf ? es.wf.status : ""; color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
                }
                Column { y: 26 * Theme.u; spacing: 4 * Theme.u
                    Repeater { model: 2
                        Rectangle { width: 170 * Theme.u; height: 10 * Theme.u; color: Qt.rgba(0, 0, 0, 0.35); radius: 2
                            Rectangle { width: Math.min(1, Math.pow(es.meters.length > 11 + index ? es.meters[11 + index] : 0, 0.6)) * parent.width; height: parent.height; radius: 2
                                color: (es.meters.length > 11 + index ? es.meters[11 + index] : 0) > 0.98 ? Theme.recRed : "#7FD6B0" } } }
                }
                Row { y: 62 * Theme.u; spacing: 6 * Theme.u
                    KeyButton { objectName: "capArm"; width: 84 * Theme.u; height: 30 * Theme.u; dark: !(es.wf && es.wf.armed); active: !!(es.wf && es.wf.armed); tint: Theme.brass
                        text: es.wf && es.wf.armed ? "ARMED" : "ARM"; fontSize: 10.5 * Theme.u; onClicked: es.smp(es.wf && es.wf.armed ? "capDisarm" : "capArm") }
                    KeyButton { objectName: "capRec"; width: 110 * Theme.u; height: 30 * Theme.u; dark: !(es.wf && es.wf.recording); active: !!(es.wf && es.wf.recording); tint: Theme.recRed
                        text: es.wf && es.wf.recording ? "■ " + es.wf.seconds.toFixed(1) + " s" : "● REC"; fontSize: 10.5 * Theme.u; onClicked: es.smp("capRec") }
                }
                Row { y: 98 * Theme.u; spacing: 4 * Theme.u
                    Repeater { model: [["trim", "TRIM"], ["norm", "NORM"], ["root", "ROOT"], ["zone", "→ ZONE"]]
                        KeyButton { width: 62 * Theme.u; height: 24 * Theme.u; dark: !(es.wf && es.wf.opts[modelData[0]]); active: !!(es.wf && es.wf.opts[modelData[0]]); tint: Theme.brass
                            text: modelData[1]; fontSize: 9 * Theme.u; onClicked: es.smp("capOpt", modelData[0], es.wf && es.wf.opts[modelData[0]] ? 0 : 1) } }
                }
                Text { y: 128 * Theme.u; width: parent.width; wrapMode: Text.WordWrap; text: es.wf ? es.wf.message : ""; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 10.5 * Theme.u }
            }
        }
        // AUTO SAMPLE
        Item { visible: es.view === "AUTO" && es.wf !== null; anchors.fill: parent
            Column { x: 10 * Theme.u; width: parent.width * 0.5; spacing: 5 * Theme.u
                Text { text: au ? (au.trigger < 8 ? "PLAYS  TRACK " + (au.trigger + 1) + "  (internal, sample-accurate)" : "PLAYS  MIDI OUT  →  " + (au.dests.length ? au.dests[Math.max(0, au.dest - 1)] || "CONNECTED PORTS" : "NO DESTINATION")) : ""; color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
                Text { text: au ? "RECORDS  " + (au.trigger < 8 ? "that track's output (post-FX)" : (es.wf.armed ? "the armed CAPTURE source (" + es.wf.status + ")" : "— ARM A SOURCE ON THE CAPTURE TAB FIRST")) : ""; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                Text { text: au ? au.notes.length + " NOTES  ×  " + au.layers + " VELOCITY LAYER" + (au.layers > 1 ? "S" : "") + "  =  " + au.notes.length * au.layers + " TAKES" : ""; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                Text { text: au ? es.noteName(au.low) + " … " + es.noteName(au.high) + "   every " + au.step + " st   ·   hold " + au.length.toFixed(1) + " s   ·   tail " + au.tail.toFixed(1) + " s" : ""; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                Rectangle { width: parent.width; height: 12 * Theme.u; radius: 3; color: Qt.rgba(0, 0, 0, 0.35)
                    Rectangle { width: au && au.total > 0 ? parent.width * au.done / au.total : 0; height: parent.height; radius: 3; color: "#7FD6B0" } }
                Text { text: au ? au.status + (au.running ? "   " + au.done + " / " + au.total : "") : ""; color: Theme.lcd; font.family: Theme.narrow; font.pixelSize: 12 * Theme.u }
            }
            Row { x: parent.width * 0.55; y: 6 * Theme.u; spacing: 6 * Theme.u
                KeyButton { objectName: "autoStart"; width: 100 * Theme.u; height: 32 * Theme.u; dark: !(au && au.running); active: !!(au && au.running); tint: Theme.recRed
                    text: au && au.running ? "■ CANCEL" : "● START"; fontSize: 11 * Theme.u; onClicked: es.smp(au && au.running ? "autoCancel" : "autoStart") }
                KeyButton { objectName: "autoKeep"; visible: au && au.running; width: 90 * Theme.u; height: 32 * Theme.u; dark: true; text: "KEEP SO FAR"; fontSize: 9.5 * Theme.u; onClicked: es.smp("autoKeep") }
                KeyButton { objectName: "autoUndo"; visible: au && au.canUndo && !au.running; width: 80 * Theme.u; height: 32 * Theme.u; dark: true; text: "UNDO"; fontSize: 10.5 * Theme.u; onClicked: es.smp("autoUndo") }
            }
        }
    }

    // ---- knobs of the page that goes with the tab ----
    // Dials grow to fill the card: limited by the cell width and by the height left for the (one or two) rows.
    readonly property bool twoRows: es.view !== "SAMPLE" || !!(es.pg && es.pg.SAMPLE && es.pg.SAMPLE.knobs.length > 4)
    readonly property real cellW: (knobs.width - 16 * Theme.u) / 4
    readonly property real rowH: (knobs.height - knobs.titleH - 8 * Theme.u) / (twoRows ? 2 : 1) - 2 * Theme.u
    readonly property int firstRowCount: es.pg && es.pg[es.view] ? es.pg[es.view].knobs.slice(0, 4).filter(function (k) { return !k.unused }).length : 4   // fewer than 4 knobs: centre them
    readonly property real knobDial: Math.max(34 * Theme.u, Math.min((cellW - 4 * Theme.u), rowH - 30 * Theme.u, 150 * Theme.u) / 1.18)
    Card { painted: true; accent: Theme.enamelSage; id: knobs; title: es.view; x: 0; y: vis.y + vis.height + es.gap; width: parent.width; height: parent.height - y
        Column { x: 8 * Theme.u; y: Math.max(0, (knobs.body.height - height) / 2); spacing: 2 * Theme.u
            KnobRow { lightFace: true; x: (es.firstRowCount < 4 ? (4 - es.firstRowCount) * es.cellW / 2 : 0); pg: es.pg; page: es.view; slots: [0, 1, 2, 3]; tint: Theme.track[1]; dial: es.knobDial; armed: es.armed; cellW: es.cellW; onCall: (n, a) => es.call(n, a) }
            KnobRow { lightFace: true; visible: es.twoRows
                pg: es.pg; page: es.view; slots: [4, 5, 6, 7]; tint: Theme.track[1]; dial: es.knobDial; armed: es.armed; cellW: es.cellW; onCall: (n, a) => es.call(n, a) }
        }
    }
}
