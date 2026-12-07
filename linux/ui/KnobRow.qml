import QtQuick

// A row of parameter knobs: the given slots of one named encoder page.
Row {
    id: r
    property var pg                    // { pageName: { i, knobs } }
    property string page: "OSC"
    property var slots: [0, 1, 2, 3]
    property string mode: "SOUND"
    property color tint: Theme.brass
    property real dial: 34 * Theme.u
    property bool armed: false
    property bool lightFace: false
    property real cellW: 0             // 0 = natural width
    signal call(string name, var args)
    spacing: 0
    Repeater {
        model: r.slots
        ParamKnob {
            objectName: "pk-" + r.page + "-" + modelData
            readonly property var pdata: r.pg && r.pg[r.page] ? r.pg[r.page] : null
            k: pdata && pdata.knobs.length > modelData ? pdata.knobs[modelData] : ({ name: "", readout: "", value: 0, unused: true })
            mode: r.mode; page: pdata ? pdata.i : 0; slot: modelData; tint: r.tint; dial: r.dial; armed: r.armed; lightFace: r.lightFace
            width: r.cellW > 0 ? r.cellW : implicitWidth
            onCall: (n, a) => r.call(n, a)
        }
    }
}
