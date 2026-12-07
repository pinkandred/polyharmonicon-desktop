import QtQuick

// SEQ detail strip for a drum track: the selected hit's condition, the lane's voice settings, quantize / humanize.
Item {
    id: ep
    property var st
    property var dk: st.desk
    property var sel: null
    signal call(string name, var args)
    property real quant: 0.5
    readonly property bool hasLane: sel && sel.kind === "drum"
    readonly property int lane: hasLane ? sel.lane : -1
    readonly property var hit: (hasLane && sel.step >= 0) ? (dk.seq.hits || []).filter(function (h) { return h.r === lane && h.s === sel.step })[0] : undefined
    readonly property var laneInfo: hasLane ? dk.seq.lanes[lane] : undefined
    readonly property var pads: dk.perf.pads || []
    readonly property color tint: hasLane ? Theme.lane(lane) : Theme.brass
    readonly property var condNames: ["EVERY", "2ND", "3RD", "4TH", "1:2", "1:3", "1:4", "1ST", "FILL"]
    component Box: Rectangle {
        radius: 5 * Theme.u; color: Theme.alpha("#04191B", 0.55); border.color: "#031012"; border.width: Theme.u
        property string title: ""
        Text { x: 10 * Theme.u; y: 6 * Theme.u; text: parent.title; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
    }
    Row {
        anchors.fill: parent; spacing: 8 * Theme.u
        Box { title: ep.hasLane ? "HIT  ·  " + ep.laneInfo.name + (ep.hit ? "  ·  STEP " + (sel.step + 1) : "") : "HIT  ·  select a lane"; width: 236 * Theme.u; height: parent.height
            opacity: ep.hasLane ? 1 : 0.55
            Row { x: 12 * Theme.u; y: 26 * Theme.u; spacing: 12 * Theme.u
                Knob { instrument: true; dial: 44 * Theme.u; label: "VEL JITTER"; tint: ep.tint; value: ep.hasLane ? ep.laneInfo.vel / 100 : 0; readout: ep.hasLane ? ep.laneInfo.vel + "%" : "—"; defaultValue: 0
                    onMoved: (v) => { if (ep.hasLane) ep.call("deskDrumLaneProb", [ep.lane, "vel", Math.round(v * 100)]) } }
                Column { spacing: 4 * Theme.u
                    Text { text: "CONDITION"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                    Choice { width: 100 * Theme.u; height: 28 * Theme.u; fontSize: 10.5 * Theme.u; model: ["TRACK"].concat(ep.condNames); current: ep.hit ? ep.hit.cond : 0
                        onPicked: (i) => { if (ep.hit) ep.call("deskDrumDetail", [ep.lane, sel.step, "cond", i]) } }
                    KeyButton { objectName: "hitPin"; width: 100 * Theme.u; height: 24 * Theme.u; dark: !(ep.hit && ep.hit.pin); active: !!(ep.hit && ep.hit.pin); tint: "#E8B04E"; fontSize: 9.5 * Theme.u
                        text: ep.hit && ep.hit.pin ? "PINNED" : "PIN THIS HIT"; opacity: ep.hit ? 1 : 0.45; onClicked: { if (ep.hit) ep.call("deskGen", ["pin", ep.lane, sel.step]) } }
                }
            }
        }
        Box { title: ep.hasLane ? "VOICE  ·  " + ep.laneInfo.name : "VOICE"; width: parent.width - 236 * Theme.u - 250 * Theme.u - 16 * Theme.u; height: parent.height
            Row { x: 12 * Theme.u; y: 26 * Theme.u; spacing: 8 * Theme.u
                Repeater {
                    model: dk.perf.settings || []
                    Knob { instrument: true; width: 58 * Theme.u; dial: 42 * Theme.u; label: modelData.label; readout: modelData.readout; value: modelData.value / 100; tint: ep.tint; defaultValue: modelData.def / 100
                        onMoved: (v) => { if (ep.hasLane) ep.call("deskPadParam", [ep.lane, modelData.key, v * 100]) } }
                }
                Text { visible: !ep.hasLane; text: "select a lane to shape its voice"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 10 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        Box { title: "QUANTIZE  ·  HUMANIZE"; width: 250 * Theme.u; height: parent.height
            Row { x: 12 * Theme.u; y: 26 * Theme.u; spacing: 10 * Theme.u
                Knob { instrument: true; dial: 44 * Theme.u; label: "STRENGTH"; tint: Theme.brass; value: ep.quant; readout: Math.round(ep.quant * 100) + "%"; defaultValue: 0.5; onMoved: (v) => ep.quant = v }
                KeyButton { y: 8 * Theme.u; width: 76 * Theme.u; height: 30 * Theme.u; dark: true; text: "QUANTIZE"; fontSize: 10 * Theme.u; onClicked: ep.call("deskQuantize", [ep.quant]) }
                Knob { instrument: true; dial: 44 * Theme.u; label: "HUMANIZE"; tint: Theme.track[1]; value: dk.humanize / 100; readout: dk.humanize === 0 ? "OFF" : dk.humanize + "%"; defaultValue: 0; onMoved: (v) => ep.call("deskHumanize", [Math.round(v * 100)]) }
            }
        }
    }
}
