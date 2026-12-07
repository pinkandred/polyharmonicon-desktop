import QtQuick

// Chooses the central workspace from (mode, selected track type) and cross-fades when it changes,
// so the centre reads as one surface reconfiguring itself rather than a page change.
Item {
    id: ws
    property var st
    property string uiMode: "PLAY"
    property var sel: null
    signal select(var s)
    signal call(string name, var args)
    signal openEngine()
    signal openFx(int track, int slot)

    readonly property string kind: st.trackType
    readonly property string key: ((uiMode === "PLAY" || uiMode === "SEQ") ? "SEQPLAY" : uiMode) + (uiMode === "PLAY" || uiMode === "SEQ" || uiMode === "ENGINE" || uiMode === "MOD" ? ":" + kind : "")
    function pick() {
        switch (uiMode) {
        case "PLAY":
        case "SEQ": return kind === "drum" ? "DrumWS.qml" : kind === "chord" ? "ChordWS.qml" : kind === "texture" ? "TextureWS.qml" : "MelodicWS.qml"
        case "MIX": return "MixWS.qml"
        case "ENGINE": return "EngineWS.qml"
        case "MOD": return "ModWS.qml"
        case "FX": return "FxWS.qml"
        case "SCALE": return "ScaleWS.qml"
        case "PTRN": return "PtrnWS.qml"
        default: return "Placeholder.qml"
        }
    }
    property string shown: ""
    onKeyChanged: { shown = pick(); loader.opacity = 0; fadeIn.restart() }
    Component.onCompleted: { shown = pick() }
    NumberAnimation { id: fadeIn; target: loader; property: "opacity"; to: 1; duration: 140; easing.type: Easing.OutQuad }
    Loader {
        id: loader
        anchors.fill: parent
        source: ws.shown
        onLoaded: {
            item.st = Qt.binding(function () { return ws.st })
            if (item.uiMode !== undefined) item.uiMode = Qt.binding(function () { return ws.uiMode })
            if ("sel" in item) item.sel = Qt.binding(function () { return ws.sel })
        }
        Connections { target: loader.item; ignoreUnknownSignals: true
            function onCall(n, a) { ws.call(n, a) }
            function onSelect(s) { ws.select(s) }
            function onOpenEngine() { ws.openEngine() }
            function onOpenFx(t, sl) { ws.openFx(t, sl) } }
    }
}
