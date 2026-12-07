import QtQuick

// Right-hand strip of the drum workspace: the selected hit's details (velocity, offset) and its lane's
// generative settings (probability, ratchet), plus lane clear. All controls write through the same
// AppState paths the hardware encoders use.
Item {
    id: sp
    objectName: "stepPanel"
    property var st
    property var dk: st.desk
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    readonly property bool hasLane: sel && sel.kind === "drum"
    readonly property int lane: hasLane ? sel.lane : -1
    readonly property int step: hasLane ? sel.step : -1
    readonly property var hit: (hasLane && step >= 0) ? (dk.seq.hits || []).filter(function (h) { return h.r === lane && h.s === step })[0] : null
    readonly property var laneInfo: hasLane ? dk.seq.lanes[lane] : null
    readonly property color tint: hasLane ? Theme.lane(lane) : Theme.brass

    function neighbour(dir) {
        if (!hasLane) return
        var hs = (dk.seq.hits || []).filter(function (h) { return h.r === lane }).map(function (h) { return h.s }).sort(function (a, b) { return a - b })
        if (!hs.length) return
        var cur = step, next = -1, i
        if (dir > 0) { for (i = 0; i < hs.length; i++) if (hs[i] > cur) { next = hs[i]; break }; if (next < 0) next = hs[0] }
        else { for (i = hs.length - 1; i >= 0; i--) if (hs[i] < cur) { next = hs[i]; break }; if (next < 0) next = hs[hs.length - 1] }
        select({ kind: "drum", lane: lane, step: next })
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter; y: 4 * Theme.u; spacing: 6 * Theme.u; width: parent.width
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: "STEP"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
        Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 6 * Theme.u
            KeyButton { width: 34 * Theme.u; height: 26 * Theme.u; dark: true; text: "‹"; fontSize: 15 * Theme.u; onClicked: sp.neighbour(-1) }
            KeyButton { width: 34 * Theme.u; height: 26 * Theme.u; dark: true; text: "›"; fontSize: 15 * Theme.u; onClicked: sp.neighbour(1) }
        }
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: sp.hit ? (sp.laneInfo.name + " · " + (sp.step + 1)) : (sp.hasLane ? sp.laneInfo.name : "—")
            color: sp.tint; font.family: Theme.sans; font.bold: true; font.pixelSize: 10.5 * Theme.u; elide: Text.ElideRight; width: parent.width; horizontalAlignment: Text.AlignHCenter }
        Knob { instrument: true; anchors.horizontalCenter: parent.horizontalCenter; dial: 40 * Theme.u; label: "VELOCITY"; tint: sp.tint; opacity: sp.hit ? 1 : 0.4
            value: sp.hit ? sp.hit.vel : 0.7; defaultValue: 0.7; readout: sp.hit ? Math.round(sp.hit.vel * 100) + "%" : "—"
            onMoved: (v) => { if (sp.hit) sp.call("deskDrumDetail", [sp.lane, sp.step, "vel", Math.max(0.02, v)]) } }
        Knob { instrument: true; anchors.horizontalCenter: parent.horizontalCenter; dial: 40 * Theme.u; label: "PROBABILITY"; tint: sp.tint; opacity: sp.hasLane ? 1 : 0.4
            value: sp.hasLane ? (100 - sp.laneInfo.drop) / 100 : 1; defaultValue: 1; readout: sp.hasLane ? (100 - sp.laneInfo.drop) + "%" : "—"
            onMoved: (v) => { if (sp.hasLane) sp.call("deskDrumLaneProb", [sp.lane, "drop", Math.round((1 - v) * 100)]) } }
        Knob { instrument: true; anchors.horizontalCenter: parent.horizontalCenter; dial: 40 * Theme.u; label: "RATCHET"; tint: sp.tint; opacity: sp.hasLane ? 1 : 0.4
            value: sp.hasLane ? sp.laneInfo.ratchet / 100 : 0; defaultValue: 0; readout: sp.hasLane ? sp.laneInfo.ratchet + "%" : "—"
            onMoved: (v) => { if (sp.hasLane) sp.call("deskDrumLaneProb", [sp.lane, "ratchet", Math.round(v * 100)]) } }
        Knob { instrument: true; anchors.horizontalCenter: parent.horizontalCenter; dial: 40 * Theme.u; label: "OFFSET"; tint: sp.tint; opacity: sp.hit ? 1 : 0.4
            value: sp.hit ? sp.hit.nudge / 750 : 0; defaultValue: 0; readout: sp.hit ? "+" + (sp.hit.nudge / 10).toFixed(1) + "%" : "—"
            onMoved: (v) => { if (sp.hit) sp.call("deskDrumDetail", [sp.lane, sp.step, "nudge", Math.round(v * 750)]) } }
        KeyButton { anchors.horizontalCenter: parent.horizontalCenter; width: parent.width - 6 * Theme.u; height: 26 * Theme.u; dark: !dk.tracks[st.track].muted; active: dk.tracks[st.track].muted; tint: "#D98A3A"; text: "MUTE"; fontSize: 10.5 * Theme.u
            onClicked: sp.call("deskMute", [st.track]) }
        KeyButton { anchors.horizontalCenter: parent.horizontalCenter; width: parent.width - 6 * Theme.u; height: 26 * Theme.u; dark: !dk.tracks[st.track].solo; active: dk.tracks[st.track].solo; tint: "#D9B84A"; text: "SOLO"; fontSize: 10.5 * Theme.u
            onClicked: sp.call("deskSolo", [st.track]) }
        KeyButton { anchors.horizontalCenter: parent.horizontalCenter; width: parent.width - 6 * Theme.u; height: 26 * Theme.u; dark: true; text: "CLEAR"; fontSize: 10.5 * Theme.u; opacity: sp.hasLane ? 1 : 0.4
            onClicked: { if (sp.hasLane) sp.call("deskDrumLaneClear", [sp.lane]) } }
    }
}
