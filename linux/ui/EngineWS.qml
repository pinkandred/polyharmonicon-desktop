import QtQuick

// ENGINE: the selected track's sound engine. The engine tabs choose it (SUB · WAVE · SMPL · GRAN · FM · DRONE · MIDI for pitched
// tracks); the workspace below reorganises around that synthesis method — its real parameters, drawn as what they do.
Item {
    id: ew
    property var st
    property var dk: st.desk
    property string uiMode: "ENGINE"
    signal call(string name, var args)
    signal select(var s)
    readonly property var ei: dk.engineMain
    readonly property var pages: dk.params ? dk.params.pages : []
    readonly property var pg: { var m = {}; for (var i = 0; i < pages.length; i++) m[pages[i].name] = { i: i, knobs: pages[i].knobs }; return m }
    readonly property bool armed: dk.mapping !== undefined && dk.mapping.bank !== undefined
    readonly property string kind: pg.OSC ? "sub" : pg.OPS ? "fm" : pg.TEXTURE ? "gran" : pg.DRUM ? "drum" : pg.SAMPLE ? "sample" : pg.MIDI ? "midi" : pg.DRONE ? "drone" : ""
    readonly property string source: ({ sub: "EngineSub.qml", fm: "EngineFM.qml", gran: "EngineGran.qml", drum: "EngineDrum.qml", sample: "EngineSample.qml", midi: "EngineMidi.qml", drone: "EngineDrone.qml" })[kind] || ""
    readonly property color tc: Theme.track[st.track]
    readonly property var engineNames: ["SUB", "WAVE", "SMPL", "GRAN", "FM", "DRONE", "MIDI"]
    readonly property var engineIds: [0, 1, 2, 3, 4, 6, 5]      // = AppState.melodicEngineOrder

    Well {
        anchors.fill: parent
        Item {
            id: head
            x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; height: 44 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; x: 6 * Theme.u; spacing: 10 * Theme.u
                ModeGlyph { kind: "gear"; size: 26 * Theme.u; ink: Theme.lcd; anchors.verticalCenter: parent.verticalCenter }
                GlowText { text: "ENGINE"; color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: ew.tc; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "TRACK " + (st.track + 1); color: ew.tc; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: ew.tc; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: dk.tracks[st.track].name; color: ew.tc; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
            Row { anchors.right: parent.right; anchors.rightMargin: 6 * Theme.u; anchors.verticalCenter: parent.verticalCenter; spacing: 8 * Theme.u
                Text { text: "TRACK TYPE"; color: Theme.lcdDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 1.2 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Repeater { model: ei.types
                    KeyButton { objectName: "typeBtn-" + modelData; width: 78 * Theme.u; height: 30 * Theme.u; dark: ei.type !== modelData; active: ei.type === modelData; tint: ew.tc; text: modelData.toUpperCase(); fontSize: 10 * Theme.u
                        onClicked: ew.call("deskEngineSlot", [0, (index + 0.5) / ei.types.length * 100]) } }
            }
        }
        // engine tabs
        Row {
            id: tabs
            x: 12 * Theme.u; y: head.y + head.height + 2 * Theme.u; width: parent.width - 24 * Theme.u; height: 34 * Theme.u; spacing: 6 * Theme.u
            visible: ei.type === "melodic" || ei.type === "chord"
            Repeater { model: ew.engineNames
                KeyButton { objectName: "engTab" + index; width: (tabs.width - 6 * tabs.spacing) / 7; height: parent.height; dark: ei.engine !== ew.engineIds[index]; active: ei.engine === ew.engineIds[index]; tint: Theme.brass
                    text: modelData; fontSize: 11.5 * Theme.u; onClicked: ew.call("deskEngineSlot", [1, (index + 0.5) / 7 * 100]) } }
        }
        Text { visible: !tabs.visible; x: 14 * Theme.u; y: head.y + head.height + 10 * Theme.u
            text: ei.type === "drum" ? "DRUM VOICES  ·  each pad is its own synth voice or sample" : "TEXTURE  ·  a latched granular cloud"
            color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
        Loader {
            id: body
            x: 12 * Theme.u; y: head.y + head.height + 42 * Theme.u; width: parent.width - 24 * Theme.u; height: parent.height - y - 12 * Theme.u
            source: ew.source
            onLoaded: { item.st = Qt.binding(function () { return ew.st }); item.pg = Qt.binding(function () { return ew.pg }); item.ei = Qt.binding(function () { return ew.ei })
                        if ("armed" in item) item.armed = Qt.binding(function () { return ew.armed }) }
            Connections { target: body.item; ignoreUnknownSignals: true; function onCall(n, a) { ew.call(n, a) } }
        }
    }
}
