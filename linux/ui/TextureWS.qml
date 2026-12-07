import QtQuick

// PLAY · texture track: an XY surface (read position × grain density) over a latched granular cloud, eight scene
// presets, and a one-row automation lane. The instrument's own texture performance, given room.
Item {
    id: tw
    property var st
    property var dk: st.desk
    property string uiMode: "PLAY"
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    signal openEngine()
    readonly property var perf: dk && dk.perf ? dk.perf : ({})
    readonly property real px: perf.x !== undefined ? perf.x : 0.5
    readonly property real py: perf.y !== undefined ? perf.y : 0.3
    readonly property color tc: Theme.track[st.track]
    readonly property real gap: 8 * Theme.u
    Well {
        anchors.fill: parent
        WorkHeader { id: hdr; x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; st: tw.st; mode: tw.uiMode; sequencer: false
            onCall: (n, a) => tw.call(n, a); onOpenEngine: tw.openEngine() }
        Card { id: xy; title: "TEXTURE  ·  position ↔   density ↕"; x: 12 * Theme.u; y: hdr.y + hdr.height + 2 * Theme.u; width: parent.width - 24 * Theme.u; height: (parent.height - y - 12 * Theme.u) * 0.56
            Item {
                id: pad
                x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u
                GrainCloud { anchors.fill: parent; position: tw.px; density: tw.py * 100; size: 40; spray: 12; jitter: 10; pitch: 12 }
                Rectangle { x: tw.px * parent.width - 1; width: 2; height: parent.height; color: Theme.alpha("#FFE2A8", 0.6) }
                Rectangle { y: (1 - tw.py) * parent.height - 1; width: parent.width; height: 2; color: Theme.alpha("#FFE2A8", 0.35) }
                Rectangle { x: tw.px * parent.width - 8 * Theme.u; y: (1 - tw.py) * parent.height - 8 * Theme.u; width: 16 * Theme.u; height: width; radius: width / 2; color: "transparent"; border.color: "#FFE2A8"; border.width: Math.max(1.5, Theme.u * 1.6) }
                Text { visible: tw.perf.hasSource === false; anchors.centerIn: parent; text: "load a sample (ENGINE) or pick a live source to play the texture"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 12 * Theme.u }
                MouseArea { anchors.fill: parent
                    function go(m) { tw.call("deskTexXY", [Math.max(0, Math.min(1, m.x / width)), Math.max(0, Math.min(1, 1 - m.y / height))]) }
                    onPressed: (m) => go(m); onPositionChanged: (m) => { if (pressed) go(m) } }
            }
        }
        Row {
            id: presets
            x: 12 * Theme.u; y: xy.y + xy.height + tw.gap; width: parent.width - 24 * Theme.u; height: 84 * Theme.u; spacing: tw.gap
            Repeater { model: 8
                PadTile { width: (presets.width - 7 * tw.gap) / 8; height: presets.height; tint: Theme.track[index]; label: "SCENE " + (index + 1)
                    sub: (tw.perf.preset === index && tw.perf.playing) ? "playing" : (tw.perf.preset === index ? "selected" : ""); accent: tw.perf.preset === index
                    onDown: tw.call("deskTexPreset", [index]) } }
        }
        Card { title: "AUTOMATION  ·  one lane per step"; x: 12 * Theme.u; y: presets.y + presets.height + tw.gap; width: parent.width - 24 * Theme.u; height: parent.height - y - 12 * Theme.u
            Item { id: lane; x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u
                readonly property var arr: dk.seq.auto || []
                Repeater { model: 16
                    Item { x: index * lane.width / 16; width: lane.width / 16; height: lane.height
                        readonly property int v: lane.arr.length > index + dk.seq.page * 16 ? lane.arr[index + dk.seq.page * 16] : -1
                        Rectangle { anchors.fill: parent; anchors.margins: 1.5; radius: 2 * Theme.u; color: (index % 4 === 0) ? "#0F3132" : "#0B2628" }
                        Rectangle { visible: v >= 0; x: 2; width: parent.width - 4; height: 6 * Theme.u; radius: 2 * Theme.u; y: (lane.height - height) * (1 - v / 7); color: Theme.track[Math.max(0, v)] }
                        MouseArea { anchors.fill: parent; onPressed: (m) => tw.call("deskTexAuto", [index + dk.seq.page * 16, Math.max(0, Math.min(7, Math.round((1 - m.y / height) * 7)))]) }
                    } }
            }
        }
    }
}
