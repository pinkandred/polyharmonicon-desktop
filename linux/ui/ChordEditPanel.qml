import QtQuick

// SEQ detail strip for a chord track: key/scale, the selected chord's properties, how new chords are made.
Item {
    id: ep
    property var st
    property var dk: st.desk
    property var sel: null
    property int newHold: 2
    signal call(string name, var args)
    signal select(var s)
    signal setNewHold(int n)
    readonly property var chord: (sel && sel.kind === "chord") ? (dk.seq.chords || []).filter(function (c) { return c.s === sel.s })[0] : undefined
    readonly property bool has: chord !== undefined
    readonly property var vars: ["", "7th", "maj7", "sus4", "add9", "Inv1", "Inv2"]
    readonly property var varNames: ["TRIAD", "7TH (diatonic)", "MAJ7", "SUS4", "ADD9", "1ST INVERSION", "2ND INVERSION"]
    readonly property var romans: ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"]

    component Box: Rectangle {
        radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
        property string title: ""
        Text { x: 10 * Theme.u; y: 6 * Theme.u; text: parent.title; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
    }
    Row {
        anchors.fill: parent; spacing: 8 * Theme.u
        Box { title: "SCALE"; width: 168 * Theme.u; height: parent.height
            Column { x: 10 * Theme.u; y: 26 * Theme.u; width: parent.width - 20 * Theme.u; spacing: 8 * Theme.u
                Choice { width: parent.width; height: 32 * Theme.u; fontSize: 12 * Theme.u; model: dk.scales.map(function (s) { return dk.keyNames[dk.root] + " " + s })
                    current: Math.max(0, dk.scales.indexOf(dk.scale)); display: dk.keyNames[dk.root] + " " + dk.scale
                    onPicked: (i) => ep.call("deskScale", [dk.root, dk.scales[i]]) }
                Text { text: "chord pads and names follow\nthe key and scale"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
            }
        }
        Box { title: ep.has ? "CHORD EDIT  ·  " + ep.chord.name + "  ·  STEP " + (ep.chord.s + 1) : "CHORD EDIT  ·  select a chord"; width: parent.width - 168 * Theme.u - 250 * Theme.u - 16 * Theme.u; height: parent.height
            opacity: ep.has ? 1 : 0.55
            Row { x: 12 * Theme.u; y: 24 * Theme.u; spacing: 14 * Theme.u
                Column { spacing: 4 * Theme.u; width: 74 * Theme.u
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "DEGREE"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 3 * Theme.u
                        KeyButton { width: 30 * Theme.u; height: 26 * Theme.u; dark: true; text: "−"; fontSize: 13 * Theme.u
                            onClicked: if (ep.has) { var d = Math.max(0, ep.chord.deg - 1); ep.call("deskChordMove", [ep.chord.s, ep.chord.s, d]) } }
                        KeyButton { width: 30 * Theme.u; height: 26 * Theme.u; dark: true; text: "+"; fontSize: 13 * Theme.u
                            onClicked: if (ep.has) { var d = Math.min(7, ep.chord.deg + 1); ep.call("deskChordMove", [ep.chord.s, ep.chord.s, d]) } }
                    }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: ep.has ? ep.romans[ep.chord.deg] : "—"; color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: 13 * Theme.u }
                }
                Column { spacing: 4 * Theme.u
                    Text { text: "VARIATION"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Choice { width: 150 * Theme.u; height: 30 * Theme.u; fontSize: 11 * Theme.u; model: ep.varNames; current: ep.has ? Math.max(0, ep.vars.indexOf(ep.chord["var"])) : 0
                        onPicked: (i) => { if (ep.has) ep.call("deskChordVar", [ep.chord.s, ep.vars[i]]) } }
                    Text { text: ep.has ? ep.chord.name : ""; color: Theme.track[(ep.has ? ep.chord.deg : 0) % 8]; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u }
                }
                Knob { instrument: true; dial: 44 * Theme.u; label: "HOLD"; tint: "#E8B04E"; value: ep.has ? Math.min(1, ep.chord.len / 16) : 0; readout: ep.has ? ep.chord.len + " st" : "—"; defaultValue: 0.125
                    onMoved: (v) => { if (ep.has) ep.call("deskChordLen", [ep.chord.s, Math.max(1, Math.round(v * 16))]) } }
            }
        }
        Box { title: "NEW CHORDS"; width: 250 * Theme.u; height: parent.height
            Column { x: 10 * Theme.u; y: 26 * Theme.u; width: parent.width - 20 * Theme.u; spacing: 8 * Theme.u
                Choice { width: parent.width; height: 30 * Theme.u; caption: "BRUSH (from the pads)"; fontSize: 11 * Theme.u; model: ep.varNames; current: Math.max(0, ep.vars.indexOf(dk.chordSet.brush))
                    onPicked: (i) => ep.call("deskChordBrush", [ep.vars[i]]) }
                Row { spacing: 8 * Theme.u
                    Text { text: "HOLD"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                    Repeater { model: [1, 2, 4, 8]
                        KeyButton { width: 36 * Theme.u; height: 26 * Theme.u; dark: ep.newHold !== modelData; active: ep.newHold === modelData; tint: Theme.brass; text: modelData; fontSize: 11 * Theme.u
                            onClicked: ep.setNewHold(modelData) } }
                }
                Text { text: "click an empty cell to place a chord"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
            }
        }
    }
}
