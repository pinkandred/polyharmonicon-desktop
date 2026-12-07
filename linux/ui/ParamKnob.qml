import QtQuick

// A knob bound to one slot of an encoder page. `k` is the snapshot's knob object {name, readout, value(0…100), pid?, mod?}.
// Turning it goes through the same encoder path as the hardware knob (including MAP: while an LFO is armed, touching a
// mappable knob assigns it as that LFO's target).
Item {
    id: p
    property var k: ({ name: "", readout: "", value: 0, unused: true })
    property string mode: "SOUND"          // SOUND | FX
    property int page: 0
    property int slot: 0
    property color tint: Theme.brass
    property real dial: 34 * Theme.u
    property bool armed: false             // an LFO is waiting for a target
    property bool lightFace: false
    signal call(string name, var args)
    readonly property real effectiveDial: Math.max(18 * Theme.u, Math.min(dial * 1.18, width - 4 * Theme.u))
    implicitWidth: Math.max(dial, 52 * Theme.u); implicitHeight: effectiveDial + 30 * Theme.u
    width: implicitWidth; height: implicitHeight
    visible: !k.unused
    Knob {
        instrument: true
        fitLabels: true
        anchors.fill: parent
        dial: p.effectiveDial; label: p.k.name; readout: p.k.readout; value: p.k.value / 100; tint: p.armed && p.k.pid ? "#FFE9A0" : p.tint
        labelColor: p.lightFace ? Theme.ink : Theme.screenDim; readoutColor: p.lightFace ? Theme.inkSoft : Theme.screenInk
        defaultValue: 0.5
        onMoved: (v) => p.call("deskKnob", [p.mode, p.page, p.slot, v * 100])
        onPressedKnob: { if (p.armed && p.k.pid) p.call("deskKnob", [p.mode, p.page, p.slot, p.k.value]) }
        onReleased: {}
    }
    Rectangle { visible: p.k.mod === true; x: parent.width / 2 + p.dial / 2 - 6 * Theme.u; y: 0; width: 7 * Theme.u; height: width; radius: width / 2; color: "#FFE9A0"; border.color: Theme.brassLo }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.NoButton; onDoubleClicked: {} }
}
