import QtQuick

// MIX: an eight-channel console. Every track keeps its colour; level (fader + meter), pan, mute/solo,
// the track's insert chain and the sound it plays; master section on the right.
Item {
    id: mx
    property var st
    property var dk: st.desk
    property string uiMode: "MIX"
    property var meters: panel.meters
    signal call(string name, var args)
    signal select(var s)
    signal openFx(int track, int slot)
    readonly property real masterW: 132 * Theme.u
    Well {
        anchors.fill: parent
        Item {
            id: head
            x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; height: 44 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; x: 6 * Theme.u; spacing: 10 * Theme.u
                ModeGlyph { kind: "sliders"; size: 26 * Theme.u; ink: Theme.screenInk; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "MIX"; color: Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: Theme.brass; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "TRACKS " + (st.trackPage * 8 + 1) + "–" + (st.trackPage * 8 + 8); color: Theme.creamHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 22 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        Row {
            id: strips
            x: 12 * Theme.u; y: head.y + head.height + 4 * Theme.u
            width: parent.width - 24 * Theme.u - mx.masterW - 8 * Theme.u; height: parent.height - y - 12 * Theme.u
            spacing: 6 * Theme.u
            Repeater {
                model: 8
                Item {
                    id: ch
                    readonly property int trk: dk.trackPage * 8 + index          // the eight strips show the track page (tracks 1–8 / 9–16)
                    readonly property var ti: dk.tracks[trk]
                    readonly property color tc: Theme.strip[trk % 8]
                    readonly property int meterIdx: trk < 8 ? trk : 15 + trk - 8   // panel.meters: tracks 9–16 are appended after the tape / capture slots
                    width: (strips.width - 7 * strips.spacing) / 8; height: strips.height
                    Rectangle { x: 0; y: 2 * Theme.u; width: parent.width; height: parent.height; radius: 5 * Theme.u; color: "#66000000" }
                    Rectangle { anchors.fill: parent; radius: 5 * Theme.u; color: ch.tc; border.color: st.track === ch.trk ? Theme.creamHi : Theme.darker(ch.tc, 0.5); border.width: st.track === ch.trk ? Math.max(2, Theme.u * 2) : Theme.u }
                    Rectangle { anchors.fill: parent; anchors.margins: 3 * Theme.u; radius: 3 * Theme.u; color: "transparent"; border.color: Theme.alpha("#FFFFFF", 0.22); border.width: Theme.u }
                    Repeater { model: [[5, 5], [1, 5], [5, 1], [1, 1]]
                        Screw { size: 6 * Theme.u; turn: index + 0.5; x: modelData[0] === 5 ? 3 * Theme.u : ch.width - 9 * Theme.u; y: modelData[1] === 5 ? 3 * Theme.u : ch.height - 9 * Theme.u } }
                    // header tile
                    Rectangle {
                        id: tile
                        x: 4 * Theme.u; y: 4 * Theme.u; width: parent.width - 8 * Theme.u; height: 40 * Theme.u; radius: 4 * Theme.u
                        color: "transparent"
                        opacity: ch.ti.muted ? 0.5 : 1
                        Column { anchors.centerIn: parent
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: ch.trk + 1; color: "#22231B"; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: ch.ti.name; color: "#22231B"; font.family: Theme.narrow; font.bold: true; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u } }
                        MouseArea { anchors.fill: parent; onClicked: mx.call("deskTrack", [ch.trk]) }
                    }
                    // pan
                    Knob { instrument: true; id: pan; objectName: "pan" + index; y: tile.y + tile.height + 8 * Theme.u; anchors.horizontalCenter: parent.horizontalCenter; dial: 56 * Theme.u; label: "PAN"; labelColor: Theme.ink; readoutColor: Theme.ink
                        tint: ch.tc; bipolar: true; value: ch.ti.pan / 100; defaultValue: 0.5
                        readout: Math.abs(ch.ti.pan - 50) < 1 ? "C" : (ch.ti.pan < 50 ? "L" + Math.round((50 - ch.ti.pan) * 2) : "R" + Math.round((ch.ti.pan - 50) * 2))
                        onMoved: (v) => mx.call("deskPan", [ch.trk, v * 100]) }
                    // fader + meter
                    Fader { id: fad; objectName: "fader" + index; x: (parent.width - 68 * Theme.u) / 2; y: pan.y + pan.height + 6 * Theme.u; width: 68 * Theme.u
                        height: parent.height - y - 46 * Theme.u
                        tint: ch.tc; value: ch.ti.vol; level: Math.pow(mx.meters.length > ch.meterIdx ? mx.meters[ch.meterIdx] : 0, 0.6)
                        onMoved: (v) => mx.call("deskVol", [ch.trk, v]) }
                    // S / M
                    Row { y: fad.y + fad.height + 6 * Theme.u; anchors.horizontalCenter: parent.horizontalCenter; spacing: 4 * Theme.u
                        KeyButton { objectName: "solo" + index; width: (ch.width - 18 * Theme.u) / 2; height: 24 * Theme.u; dark: !ch.ti.solo; active: ch.ti.solo; tint: "#D9B84A"; text: "S"; fontSize: 10.5 * Theme.u; onClicked: mx.call("deskSolo", [ch.trk]) }
                        KeyButton { objectName: "mute" + index; width: (ch.width - 18 * Theme.u) / 2; height: 24 * Theme.u; dark: !ch.ti.muted; active: ch.ti.muted; tint: "#D98A3A"; text: "M"; fontSize: 10.5 * Theme.u; onClicked: mx.call("deskMute", [ch.trk]) }
                    }
                }
            }
        }
        // ---- master ----
        Item {
            x: strips.x + strips.width + 8 * Theme.u; y: strips.y; width: mx.masterW; height: strips.height
            Rectangle { anchors.fill: parent; radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.65); border.color: Theme.alpha(Theme.brass, 0.6); border.width: Theme.u }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 10 * Theme.u; text: "MASTER"; color: Theme.creamHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }
            Fader { id: mfad; objectName: "faderMaster"; x: (parent.width - 68 * Theme.u) / 2; y: 44 * Theme.u; width: 68 * Theme.u; height: parent.height - y - 100 * Theme.u
                tint: Theme.brass; value: dk.master.vol * 100; showMeter: false
                onMoved: (v) => mx.call("deskMaster", [v / 100]) }
            // stereo meter
            Item { x: parent.width - 34 * Theme.u; y: mfad.y + mfad.railTop; width: 24 * Theme.u; height: mfad.railH
                Repeater { model: 2
                    Item { id: mcol; readonly property int chn: index; x: index * 12 * Theme.u; width: 10 * Theme.u; height: parent.height
                        Repeater { model: 24
                            Rectangle { readonly property real th: (23 - index) / 24
                                y: index * parent.height / 24; width: parent.width; height: parent.height / 24 - 1.5; radius: 1
                                readonly property real lv: Math.pow(mx.meters.length > 8 + mcol.chn ? mx.meters[8 + mcol.chn] : 0, 0.6)
                                color: lv > th * 0.98 + 0.01 ? (index < 3 ? "#F0705E" : index < 8 ? "#F2D060" : "#6FE0A8") : (index < 3 ? "#3A1C1A" : index < 8 ? "#3A331A" : "#123628") } } } } }
            Row { y: parent.height - 84 * Theme.u; anchors.horizontalCenter: parent.horizontalCenter; spacing: 6 * Theme.u
                KeyButton { objectName: "masterDim"; width: 54 * Theme.u; height: 26 * Theme.u; dark: !dk.master.dim; active: dk.master.dim; tint: Theme.brass; text: "DIM"; fontSize: 10.5 * Theme.u; onClicked: mx.call("deskMasterDim", [!dk.master.dim]) }
                KeyButton { objectName: "masterMute"; width: 54 * Theme.u; height: 26 * Theme.u; dark: !dk.master.mute; active: dk.master.mute; tint: "#D98A3A"; text: "MUTE"; fontSize: 10.5 * Theme.u; onClicked: mx.call("deskMasterMute", [!dk.master.mute]) }
            }
            Text { y: parent.height - 50 * Theme.u; width: parent.width; horizontalAlignment: Text.AlignHCenter; text: "→ SR-1 TAPE"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
            Text { y: parent.height - 34 * Theme.u; width: parent.width; horizontalAlignment: Text.AlignHCenter; text: dk.tape.on ? "tape in circuit" : "clean output"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
        }
    }
}
