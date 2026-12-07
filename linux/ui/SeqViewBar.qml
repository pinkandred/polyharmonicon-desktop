import QtQuick

// The sequencer's view strip: how much of the sequence the roll / drum grid / chord roll shows at once (16 · 32 · 64 steps), a map of the
// whole phrase with the window, the notes and the playhead on it (click or drag to move the window), ‹ › to slide it by a bar, and CHASE
// (the window follows the playhead when it runs off the edge). It is pure view state (SeqView.qml): nothing here changes a note,
// a length or a timing — the only thing that is ever sent is the page the hardware panel's own 16-column window already uses.
Item {
    id: vb
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    readonly property var seq: dk.seq || ({ len: 16, page: 0, playCol: -1 })
    readonly property int len: seq.len
    readonly property int total: SeqView.bars(len) * 16
    readonly property int cols: SeqView.cols(len)
    readonly property int first: SeqView.first(len, seq.page)
    readonly property bool pannable: SeqView.canPan(len)
    // what to draw on the map: notes / drum hits / chords all carry their step in `s`
    readonly property var marks: seq.notes || seq.hits || seq.chords || []
    readonly property color tc: Theme.track[st.track]

    function setPage(p) { if (p !== seq.page) vb.call("deskPage", [p]) }
    function pan(dir) { if (pannable) setPage(SeqView.pageAfter(len, seq.page, dir)) }

    Row {
        id: left
        anchors.verticalCenter: parent.verticalCenter; x: 2 * Theme.u; spacing: 4 * Theme.u
        Text { text: "VIEW"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1.2 * Theme.u
            anchors.verticalCenter: parent.verticalCenter; rightPadding: 2 * Theme.u }
        Repeater {
            model: SeqView.options
            KeyButton {
                objectName: "view" + modelData
                width: 30 * Theme.u; height: 19 * Theme.u; fontSize: 10 * Theme.u
                dark: SeqView.steps !== modelData; active: SeqView.steps === modelData; tint: Theme.brass
                text: modelData
                onClicked: SeqView.steps = modelData
            }
        }
    }
    Row {
        id: right
        anchors.verticalCenter: parent.verticalCenter; anchors.right: parent.right; anchors.rightMargin: 2 * Theme.u; spacing: 4 * Theme.u
        KeyButton { objectName: "viewLeft"; width: 24 * Theme.u; height: 19 * Theme.u; fontSize: 11 * Theme.u; dark: true; text: "‹"; opacity: vb.pannable ? 1 : 0.35
            onClicked: vb.pan(-1) }
        KeyButton { objectName: "viewRight"; width: 24 * Theme.u; height: 19 * Theme.u; fontSize: 11 * Theme.u; dark: true; text: "›"; opacity: vb.pannable ? 1 : 0.35
            onClicked: vb.pan(1) }
        KeyButton { objectName: "viewChase"; width: 52 * Theme.u; height: 19 * Theme.u; fontSize: 9.5 * Theme.u
            dark: !SeqView.chase; active: SeqView.chase; tint: "#E8B04E"; text: "CHASE"
            onClicked: SeqView.chase = !SeqView.chase }
    }

    // the map of the whole phrase
    Rectangle {
        id: map
        objectName: "viewMap"
        x: left.x + left.width + 10 * Theme.u; width: Math.max(0, right.x - 10 * Theme.u - x)
        anchors.verticalCenter: parent.verticalCenter; height: 16 * Theme.u
        radius: 3 * Theme.u; color: "#04191B"; border.color: "#031012"; border.width: 1
        readonly property real sw: width / vb.total
        // bars: faint wash on alternate bars + the bar number
        Repeater {
            model: SeqView.bars(vb.len)
            Item {
                x: index * 16 * map.sw; width: 16 * map.sw; height: map.height
                Rectangle { anchors.fill: parent; color: index % 2 === 1 ? Theme.alpha("#A0DCC8", 0.06) : "transparent" }
                Rectangle { x: 0; width: 1; height: parent.height; color: Theme.alpha("#8CD2BE", index === 0 ? 0 : 0.5); visible: index > 0 }
                Text { x: 3 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: index + 1; visible: width > 18 * Theme.u
                    color: Theme.screenFaint; font.family: Theme.mono; font.pixelSize: 8 * Theme.u }
            }
        }
        // what is in the phrase
        Repeater {
            model: vb.marks
            Rectangle { x: modelData.s * map.sw; y: map.height * 0.62; width: Math.max(1.5, map.sw); height: map.height * 0.3
                color: Theme.alpha(vb.tc, 0.9); visible: modelData.s < vb.len }
        }
        // the past-the-end shade
        Rectangle { x: vb.len * map.sw; width: Math.max(0, map.width - x); height: parent.height; color: Theme.alpha("#000000", 0.4); visible: vb.len < vb.total }
        // the window
        Rectangle {
            x: vb.first * map.sw; width: vb.cols * map.sw; height: parent.height; radius: 3 * Theme.u
            color: Theme.alpha(Theme.brass, 0.14); border.color: Theme.brass; border.width: Math.max(1, Theme.u)
        }
        // the playhead, across the whole phrase (also while the window is elsewhere)
        Rectangle {
            visible: st.playing && !!seq && seq.playCol >= 0
            x: Math.max(0, seq ? seq.playCol : 0) * map.sw; width: Math.max(2, Theme.u * 1.6); height: parent.height; color: "#F0A05A"
        }
        MouseArea {
            anchors.fill: parent
            function moveTo(mx) {
                var step = Math.max(0, Math.min(vb.len - 1, Math.floor(mx / map.sw)))
                // centre the window on the point, in whole bars
                var page = Math.max(0, Math.min(3, Math.round((step - vb.cols / 2) / 16)))
                if (vb.pannable) vb.setPage(SeqView.pageAfter(vb.len, page, 0))
            }
            onPressed: (m) => moveTo(m.x)
            onPositionChanged: (m) => { if (pressed) moveTo(m.x) }
        }
    }
}
