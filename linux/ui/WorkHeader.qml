import QtQuick

// Title strip of a workspace: mode · track · type, the sound name, M / S, and (for sequencer views) length + page.
Item {
    id: h
    property var st
    property var dk: st.desk
    property string mode: "PLAY"
    property bool sequencer: true
    signal call(string name, var args)
    signal openEngine()
    signal toggleGen()
    property bool genOpen: false
    readonly property int trk: st.track
    readonly property var ti: dk.tracks[trk]
    height: 44 * Theme.u

    Row {
        anchors.verticalCenter: parent.verticalCenter; x: 6 * Theme.u; spacing: 10 * Theme.u
        width: h.width - rightRow.width - 20 * Theme.u
        ModeGlyph { kind: mode === "PLAY" ? "wave" : "grid"; size: 26 * Theme.u; ink: Theme.lcd; anchors.verticalCenter: parent.verticalCenter }
        Text { textFormat: Text.StyledText; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 40 * Theme.u
            text: "<font color='" + Theme.lcd + "'>" + h.mode + "</font>  <font color='" + Theme.track[h.trk] + "'>•  TRACK " + (h.trk + 1) + "  •  " + h.ti.name + "</font>"
            color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; minimumPixelSize: 7; fontSizeMode: Text.HorizontalFit; elide: Text.ElideNone }
    }
    Row {
        id: rightRow
        anchors.right: parent.right; anchors.rightMargin: 6 * Theme.u; anchors.verticalCenter: parent.verticalCenter; spacing: 8 * Theme.u
        KeyButton { width: 134 * Theme.u; height: 32 * Theme.u; dark: true; fontSize: 10.5 * Theme.u; text: h.ti.engine + " ▸ ENGINE"; onClicked: h.openEngine() }
        KeyButton { objectName: "genToggle"; visible: h.mode === "SEQ" && (h.ti.type === "melodic" || h.ti.type === "drum"); width: 116 * Theme.u; height: 32 * Theme.u; fontSize: 10.5 * Theme.u
            dark: !h.genOpen; active: h.genOpen; tint: "#E8B04E"; text: h.genOpen ? "◂ NOTE EDIT" : "GENERATIVE ▸"; onClicked: h.toggleGen() }
        KeyButton { visible: h.ti.type === "melodic"; width: 104 * Theme.u; height: 32 * Theme.u; dark: !h.ti.follow; active: h.ti.follow; tint: "#5FB3A8"; fontSize: 10.5 * Theme.u
            text: "FOLLOW " + h.ti.followMode; onClicked: h.call("deskFollow", [h.trk]) }
        KeyButton { width: 34 * Theme.u; height: 32 * Theme.u; dark: !h.ti.muted; active: h.ti.muted; tint: "#D98A3A"; text: "M"; onClicked: h.call("deskMute", [h.trk]) }
        KeyButton { width: 34 * Theme.u; height: 32 * Theme.u; dark: !h.ti.solo; active: h.ti.solo; tint: "#D9B84A"; text: "S"; onClicked: h.call("deskSolo", [h.trk]) }
        Choice { visible: h.sequencer; width: 104 * Theme.u; height: 32 * Theme.u; fontSize: 11 * Theme.u
            model: [4, 8, 12, 16, 24, 32, 48, 64].map(function (n) { return n + " STEPS" })
            current: { var i = [4, 8, 12, 16, 24, 32, 48, 64].indexOf(h.ti.len); return i < 0 ? 3 : i }
            display: h.ti.len + " STEPS"
            onPicked: (i) => h.call("deskSeqLen", [[4, 8, 12, 16, 24, 32, 48, 64][i]]) }
        // (the BAR chooser lives in the sequencer's view strip now: VIEW 16 / 32 / 64, the phrase map, ‹ ›)
    }
}
