import QtQuick

// Mode navigation. The active key is lit; the centre workspace morphs to that mode.
Plate {
    id: mb
    property var st
    property string current: "PLAY"
    signal pick(string mode)
    radius: 8 * Theme.u
    screws: true
    readonly property color lit: "#86EAD3"      // the lit-key teal
    readonly property var modes: [
        { key: "SEQ", glyph: "grid" }, { key: "PLAY", glyph: "play" }, { key: "MOD", glyph: "wave" }, { key: "ENGINE", glyph: "gear" },
        { key: "FX", glyph: "dots" }, { key: "MIX", glyph: "sliders" }, { key: "SCALE", glyph: "keys" }, { key: "PTRN", glyph: "grid" } ]
    Row {
        anchors.fill: parent; anchors.leftMargin: 30 * Theme.u; anchors.rightMargin: 30 * Theme.u; anchors.topMargin: 9 * Theme.u; anchors.bottomMargin: 9 * Theme.u
        spacing: 8 * Theme.u
        Repeater {
            model: mb.modes
            delegate: KeyButton {
                objectName: "mode-" + modelData.key
                width: (mb.width - 60 * Theme.u - 7 * 8 * Theme.u) / 8; height: parent.height
                dark: true; active: mb.current === modelData.key; tint: mb.lit
                onClicked: mb.pick(modelData.key)
                Row { anchors.centerIn: parent; spacing: 9 * Theme.u
                    ModeGlyph { kind: modelData.glyph; size: 22 * Theme.u; ink: mb.current === modelData.key ? "#0B2B27" : Theme.screenInk; anchors.verticalCenter: parent.verticalCenter }
                    Text { text: modelData.key; color: mb.current === modelData.key ? "#0B2B27" : Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u; font.letterSpacing: 1.2 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                }
            }
        }
    }
}
