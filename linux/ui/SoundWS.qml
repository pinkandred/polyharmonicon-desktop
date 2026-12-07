import QtQuick

// SOUND: shaping the selected track's sound beyond the engine itself — modulation (three LFOs and where they are
// mapped), the arpeggiator, and the sound library (presets, samples). ENGINE chooses/configures the synthesis method;
// this is what you do to the sound it makes.
Item {
    id: sw
    property var st
    property var dk: st.desk
    property string uiMode: "SOUND"
    signal call(string name, var args)
    signal select(var s)
    readonly property var pages: dk.params ? dk.params.pages : []
    readonly property var pg: { var m = {}; for (var i = 0; i < pages.length; i++) m[pages[i].name] = { i: i, knobs: pages[i].knobs }; return m }
    readonly property bool armed: dk.mapping !== undefined && dk.mapping.bank !== undefined
    readonly property color tc: Theme.track[st.track]
    readonly property real gap: 8 * Theme.u
    readonly property var presets: dk.engineMain.presets || ({ names: [], cursor: 0 })
    Well {
        anchors.fill: parent
        Item {
            id: head
            x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; height: 44 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; x: 6 * Theme.u; spacing: 10 * Theme.u
                ModeGlyph { kind: "wave"; size: 26 * Theme.u; ink: Theme.screenInk; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "SOUND"; color: Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: sw.tc; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "TRACK " + (st.track + 1); color: sw.tc; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: sw.tc; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: dk.tracks[st.track].engine; color: sw.tc; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
            Text { visible: sw.armed; anchors.right: parent.right; anchors.rightMargin: 8 * Theme.u; anchors.verticalCenter: parent.verticalCenter
                text: "LFO ARMED — touch any knob in ENGINE to map it"; color: "#FFE9A0"; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
        }
        // three LFOs
        Row {
            id: lfos
            x: 12 * Theme.u; y: head.y + head.height + 2 * Theme.u; width: parent.width - 24 * Theme.u; height: (parent.height - y) * 0.46; spacing: sw.gap
            visible: sw.pg && sw.pg.LFO1 !== undefined
            Repeater { model: ["LFO1", "LFO2", "LFO3"]
                LfoCard { width: (lfos.width - 2 * sw.gap) / 3; height: lfos.height; pg: sw.pg; page: modelData; title: "MODULATION  ·  " + modelData.replace("LFO", "LFO "); tint: Theme.track[[5, 6, 7][index]]
                    armed: sw.armed; dk: sw.dk; onCall: (n, a) => sw.call(n, a) } }
        }
        Text { visible: !lfos.visible; x: 16 * Theme.u; y: head.y + head.height + 10 * Theme.u; text: "This engine has no modulation LFOs."; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 12 * Theme.u }
        Row {
            x: 12 * Theme.u; y: lfos.visible ? lfos.y + lfos.height + sw.gap : head.y + head.height + 2 * Theme.u
            width: parent.width - 24 * Theme.u; height: parent.height - y - 12 * Theme.u; spacing: sw.gap
            Card { visible: sw.pg && sw.pg.ARP !== undefined; accent: Theme.enamelOchre; title: "ARPEGGIATOR"; width: (parent.width - sw.gap) * 0.60; height: parent.height
                KnobRow { x: 6 * Theme.u; y: 6 * Theme.u; pg: sw.pg; page: "ARP"; slots: [0, 1, 2, 3]; tint: sw.tc; dial: 36 * Theme.u; armed: sw.armed; cellW: (parent.width - 12 * Theme.u) / 4; onCall: (n, a) => sw.call(n, a) }
                KnobRow { x: 6 * Theme.u; y: 6 * Theme.u + 78 * Theme.u; pg: sw.pg; page: "ARP"; slots: [4, 5, 6, 7]; tint: sw.tc; dial: 36 * Theme.u; armed: sw.armed; cellW: (parent.width - 12 * Theme.u) / 4; onCall: (n, a) => sw.call(n, a) }
            }
            Card { visible: sw.pg && sw.pg.LIB !== undefined; accent: Theme.enamelSage; title: "SOUND LIBRARY"; width: sw.pg && sw.pg.ARP !== undefined ? (parent.width - sw.gap) * 0.40 : parent.width; height: parent.height
                ListView {
                    x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u - 38 * Theme.u; clip: true
                    model: sw.presets.names
                    delegate: Rectangle { width: ListView.view.width; height: 24 * Theme.u; radius: 3 * Theme.u
                        color: index === sw.presets.cursor ? Theme.alpha(sw.tc, 0.35) : (ma.containsMouse ? "#12393B" : "transparent")
                        Text { x: 8 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: modelData; color: Theme.screenInk; font.family: Theme.sans; font.pixelSize: 11.5 * Theme.u }
                        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: sw.call("deskPresetCursor", [index]) } }
                    Text { visible: sw.presets.names.length === 0; text: "no saved sounds yet — SAVE stores this one"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                }
                Row { x: 8 * Theme.u; y: parent.height - 34 * Theme.u - 32 * Theme.u; spacing: 6 * Theme.u
                    KeyButton { width: 62 * Theme.u; height: 28 * Theme.u; dark: true; text: "LOAD"; fontSize: 10.5 * Theme.u; onClicked: sw.call("deskPreset", ["load"]) }
                    KeyButton { objectName: "presetSave"; width: 62 * Theme.u; height: 28 * Theme.u; dark: true; text: "SAVE"; fontSize: 10.5 * Theme.u; onClicked: sw.call("deskPreset", ["save"]) }
                    KeyButton { width: 72 * Theme.u; height: 28 * Theme.u; dark: true; text: "DELETE"; fontSize: 10.5 * Theme.u; onClicked: sw.call("deskPreset", ["delete"]) }
                }
            }
        }
    }
}
