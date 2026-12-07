import QtQuick

// SEQ detail strip for a melodic track: the key/scale, the selected note's properties, quantize.
Item {
    id: ep
    property var st
    property var dk: st.desk
    property var sel: null
    signal call(string name, var args)
    signal select(var s)
    readonly property var note: (sel && sel.kind === "note") ? (dk.seq.notes || []).filter(function (n) { return n.r === sel.r && n.s === sel.s })[0] : undefined
    readonly property bool has: note !== undefined
    property real quant: 0.5
    readonly property var condNames: ["EVERY", "2ND", "3RD", "4TH", "1:2", "1:3", "1:4", "1ST", "FILL"]
    function set(key, v) { if (has) ep.call("deskNoteDetail", [note.r, note.s, key, v]) }
    function shiftPitch(d) {
        if (!has) return
        var chrom = dk.chromatic
        if (chrom) ep.call("deskNoteSetSemitone", [note.r, note.s, note.s, note.st + d, -1, -1, -1])
        else ep.call("deskNoteSet", [note.r, note.s, note.s, note.deg + d, 0, -1, -1, -1])
        // the selection follows the note to its new row
        var nd = dk.chromatic ? rateDeg(note.st + d) : note.deg + d
        ep.select({ kind: "note", r: 7 - (((nd % 7) + 7) % 7), s: note.s })
    }
    function rateDeg(semitone) {
        var iv = dk.seq.intervals, oct = Math.floor(semitone / 12), within = ((semitone % 12) + 12) % 12, best = 0, bd = 99
        for (var i = 0; i < iv.length; i++) { var d = Math.abs(iv[i] - within); if (d < bd) { bd = d; best = i } }
        return oct * iv.length + best
    }

    component Box: Rectangle {
        radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
        property string title: ""
        Text { x: 10 * Theme.u; y: 6 * Theme.u; text: parent.title; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
    }

    Row {
        anchors.fill: parent; spacing: 8 * Theme.u
        // ---- scale ----
        Box { title: "SCALE"; width: 168 * Theme.u; height: parent.height
            Column { x: 10 * Theme.u; y: 26 * Theme.u; width: parent.width - 20 * Theme.u; spacing: 8 * Theme.u
                Choice { width: parent.width; height: 32 * Theme.u; fontSize: 12 * Theme.u; model: dk.scales.map(function (s, i) { return dk.keyNames[dk.root] + " " + s })
                    current: Math.max(0, dk.scales.indexOf(dk.scale)); display: dk.keyNames[dk.root] + " " + dk.scale
                    onPicked: (i) => ep.call("deskScale", [dk.root, dk.scales[i]]) }
                KeyButton { width: parent.width; height: 32 * Theme.u; dark: !dk.chromatic; active: dk.chromatic; tint: Theme.track[4]; text: "CHROMATIC"; fontSize: 11 * Theme.u
                    onClicked: ep.call("deskChromatic", []) }
                Text { text: dk.chromatic ? "every pitch is available" : "scale tones only"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
            }
        }
        // ---- note edit ----
        Box { title: ep.has ? "NOTE EDIT  ·  " + ep.note.name + "  ·  STEP " + (ep.note.s + 1) : "NOTE EDIT  ·  select a note"; width: parent.width - 168 * Theme.u - 232 * Theme.u - 16 * Theme.u; height: parent.height
            opacity: ep.has ? 1 : 0.55
            Row { x: 8 * Theme.u; y: 22 * Theme.u; spacing: Math.max(2 * Theme.u, (parent.width - 16 * Theme.u - 400 * Theme.u) / 6)
                Column { spacing: 4 * Theme.u; width: 58 * Theme.u
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "PITCH"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 3 * Theme.u
                        KeyButton { width: 26 * Theme.u; height: 24 * Theme.u; dark: true; text: "−"; fontSize: 13 * Theme.u; onClicked: ep.shiftPitch(-1) }
                        KeyButton { width: 26 * Theme.u; height: 24 * Theme.u; dark: true; text: "+"; fontSize: 13 * Theme.u; onClicked: ep.shiftPitch(1) }
                    }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: ep.has ? ep.note.name : "—"; color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: 13 * Theme.u }
                }
                Knob { instrument: true; dial: 44 * Theme.u; label: "VELOCITY"; tint: Theme.track[st.track]; value: ep.has ? ep.note.vel : 0; readout: ep.has ? Math.round(ep.note.vel * 100) + "%" : "—"; defaultValue: 0.7
                    onMoved: (v) => ep.set("vel", Math.max(0.02, v)) }
                Knob { instrument: true; dial: 44 * Theme.u; label: "LENGTH"; tint: "#E8B04E"; value: ep.has ? (ep.note.auto ? 0 : Math.min(1, ep.note.len / 16)) : 0; readout: ep.has ? (ep.note.auto ? "AUTO" : ep.note.len + " st") : "—"; defaultValue: 0
                    onMoved: (v) => ep.set("len", Math.round(v * 16)) }
                Knob { instrument: true; dial: 44 * Theme.u; label: "START (μ)"; tint: "#E89C5E"; value: ep.has ? ep.note.nudge / 999 : 0; readout: ep.has ? "+" + (ep.note.nudge / 10).toFixed(1) + "%" : "—"; defaultValue: 0
                    onMoved: (v) => ep.set("nudge", Math.round(v * 999)) }
                Column { spacing: 4 * Theme.u; width: 76 * Theme.u
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "NUDGE"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 3 * Theme.u
                        KeyButton { width: 34 * Theme.u; height: 24 * Theme.u; dark: true; text: "‹"; fontSize: 14 * Theme.u; onClicked: ep.set("nudge", ep.has ? Math.max(0, ep.note.nudge - 1) : 0) }
                        KeyButton { width: 34 * Theme.u; height: 24 * Theme.u; dark: true; text: "›"; fontSize: 14 * Theme.u; onClicked: ep.set("nudge", ep.has ? Math.min(999, ep.note.nudge + 1) : 0) }
                    }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "0.1% steps"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                }
                Column { spacing: 4 * Theme.u; width: 80 * Theme.u
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "CONDITION"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Choice { width: 78 * Theme.u; height: 28 * Theme.u; fontSize: 10.5 * Theme.u; model: ["TRACK"].concat(ep.condNames); current: ep.has ? ep.note.cond : 0
                        onPicked: (i) => ep.set("cond", i) }
                }
                Column { spacing: 4 * Theme.u; width: 54 * Theme.u
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "PIN"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    KeyButton { objectName: "notePin"; width: 50 * Theme.u; height: 28 * Theme.u; dark: !(ep.has && ep.note.pin); active: ep.has && ep.note.pin; tint: "#E8B04E"; fontSize: 10 * Theme.u
                        text: ep.has && ep.note.pin ? "PINNED" : "PIN"; onClicked: { if (ep.has) ep.call("deskGen", ["pin", ep.note.r, ep.note.s]) } }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "DRIFT won't\ntouch it"; horizontalAlignment: Text.AlignHCenter; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 8 * Theme.u }
                }
            }
        }
        // ---- quantize ----
        Box { title: "QUANTIZE  ·  HUMANIZE"; width: 232 * Theme.u; height: parent.height
            Row { x: 12 * Theme.u; y: 24 * Theme.u; spacing: 10 * Theme.u
                Knob { instrument: true; dial: 44 * Theme.u; label: "STRENGTH"; tint: Theme.brass; value: ep.quant; readout: Math.round(ep.quant * 100) + "%"; defaultValue: 0.5; onMoved: (v) => ep.quant = v }
                Column { spacing: 4 * Theme.u; topPadding: 6 * Theme.u
                    KeyButton { width: 76 * Theme.u; height: 30 * Theme.u; dark: true; text: "QUANTIZE"; fontSize: 10 * Theme.u; onClicked: ep.call("deskQuantize", [ep.quant]) }
                    Text { text: "pulls timing toward\nthe grid (undoable)"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 8.5 * Theme.u }
                }
                Knob { instrument: true; dial: 44 * Theme.u; label: "HUMANIZE"; tint: Theme.track[1]; value: dk.humanize / 100; readout: dk.humanize === 0 ? "OFF" : dk.humanize + "%"; defaultValue: 0; onMoved: (v) => ep.call("deskHumanize", [Math.round(v * 100)]) }
            }
        }
    }
}
