import QtQuick

// PLAY · drum track: 16 voices × 16 steps above, 16 playable pads below (named after what is loaded).
Item {
    id: pd
    property var st
    property var dk: st.desk
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    signal openEngine()
    property string uiMode: "PLAY"
    property real expand: uiMode === "SEQ" ? 1 : 0
    Behavior on expand { NumberAnimation { duration: 230; easing.type: Easing.InOutCubic } }
    readonly property real bottomH: 150 * Theme.u
    property bool genOpen: false                                  // SEQ: the GENERATIVE panel instead of the hit/voice strip
    readonly property var pads: dk.perf.pads || []
    readonly property var padSel: pads.filter(function (p) { return p.sel })[0]
    Well {
        anchors.fill: parent
        WorkHeader { id: hdr; x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; st: pd.st; mode: pd.uiMode
            genOpen: pd.genOpen; onToggleGen: pd.genOpen = !pd.genOpen
            onCall: (n, a) => pd.call(n, a); onOpenEngine: pd.openEngine() }
        DrumGrid { id: grid; compact: true
            x: 12 * Theme.u; y: hdr.y + hdr.height + 2 * Theme.u; width: parent.width - 24 * Theme.u - stepPanel.width - 6 * Theme.u
            height: ((parent.height - y) * 0.685) * (1 - pd.expand) + (parent.height - y - pd.bottomH - 10 * Theme.u) * pd.expand
            st: pd.st; sel: pd.sel; onSelect: (s) => pd.select(s); onCall: (n, a) => pd.call(n, a) }
        StepPanel { id: stepPanel; x: parent.width - width - 10 * Theme.u; y: grid.y; width: 96 * Theme.u; height: grid.height
            st: pd.st; sel: pd.sel; onSelect: (s) => pd.select(s); onCall: (n, a) => pd.call(n, a) }
        GenStrip {
            id: genBar; compact: true; oid: "d"; objectName: "dgenBar"
            x: 12 * Theme.u; y: grid.y + grid.height + 4 * Theme.u; width: parent.width - 24 * Theme.u; height: 34 * Theme.u
            st: pd.st; onCall: (n, a) => pd.call(n, a)
            opacity: Math.max(0, 1 - pd.expand * 2.2); visible: opacity > 0.01
        }
        // pads
        Item {
            id: padZone
            x: 12 * Theme.u; y: genBar.y + genBar.height * (1 - pd.expand) + 6 * Theme.u; width: parent.width - 24 * Theme.u; height: Math.max(0, parent.height - y - 10 * Theme.u)
            opacity: Math.max(0, 1 - pd.expand * 2.2); visible: opacity > 0.01
            Text { x: 4 * Theme.u; y: 0; text: "DRUM PADS  (TRACK " + (st.track + 1) + ")"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
            Item {
                id: pg
                x: 0; y: 16 * Theme.u; width: parent.width - 200 * Theme.u; height: parent.height - y
                readonly property real gap: (Theme.studio && Theme.padStyle !== "classic" ? 2.5 : 6) * Theme.u
                readonly property real pw: (width - 7 * gap) / 8
                readonly property real ph: (height - gap) / 2
                Repeater {
                    model: 16
                    PadTile {
                        objectName: "drumPad" + index
                        readonly property var info: pd.pads.length > index ? pd.pads[index] : ({ name: "", sel: false })
                        x: (index % 8) * (pg.pw + pg.gap); y: Math.floor(index / 8) * (pg.ph + pg.gap); width: pg.pw; height: pg.ph
                        tint: Theme.lane(index); label: info.name; sub: (index + 1) + ""; labelSize: 11 * Theme.u; accent: info.sel
                        onDown: pd.call("padDown", [["drumSlot", index]])
                    }
                }
            }
            // pad settings
            Rectangle {
                x: pg.width + 8 * Theme.u; y: 16 * Theme.u; width: parent.width - x; height: parent.height - y
                radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
                Text { x: 10 * Theme.u; y: 6 * Theme.u; text: "PAD SETTINGS"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
                Text { x: 10 * Theme.u; y: 22 * Theme.u; width: parent.width - 20 * Theme.u; text: pd.padSel ? pd.padSel.name : "—"; elide: Text.ElideRight; color: pd.padSel ? Theme.lane(pd.padSel.slot) : Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 13 * Theme.u }
                Row { anchors.horizontalCenter: parent.horizontalCenter; y: 44 * Theme.u; spacing: 2 * Theme.u
                    Repeater {
                        model: dk.perf.settings || []
                        Knob { instrument: true; width: 44 * Theme.u; dial: 30 * Theme.u; label: modelData.label; readout: modelData.readout; value: modelData.value / 100
                            tint: pd.padSel ? Theme.lane(pd.padSel.slot) : Theme.brass; defaultValue: modelData.def / 100
                            onMoved: (v) => pd.call("deskPadParam", [pd.padSel.slot, modelData.key, v * 100]) }
                    }
                }
            }
        }
        Item {
            x: 12 * Theme.u; width: parent.width - 24 * Theme.u; height: pd.bottomH; y: parent.height - height - 10 * Theme.u
            opacity: Math.max(0, pd.expand * 2.2 - 1.2); visible: opacity > 0.01
            DrumEditPanel { visible: !pd.genOpen; anchors.fill: parent; st: pd.st; sel: pd.sel; onCall: (n, a) => pd.call(n, a) }
            GenStrip { objectName: "dgenPanel"; oid: "dp"; visible: pd.genOpen; anchors.fill: parent; compact: false; st: pd.st; onCall: (n, a) => pd.call(n, a) }
        }
    }
}
