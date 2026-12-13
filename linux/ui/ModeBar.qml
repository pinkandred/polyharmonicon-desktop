import QtQuick

// Mode navigation. The active key is lit; the centre workspace morphs to that mode.
Plate {
    id: mb
    property var st
    property string current: "PLAY"
    signal pick(string mode)
    radius: 8 * Theme.u
    screws: true
    readonly property color lit: Theme.amber
    readonly property var modes: [
        { key: "SEQ", glyph: "grid" }, { key: "PLAY", glyph: "play" }, { key: "MOD", glyph: "wave" }, { key: "ENGINE", glyph: "gear" },
        { key: "FX", glyph: "dots" }, { key: "MIX", glyph: "sliders" }, { key: "SCALE", glyph: "keys" }, { key: "PTRN", glyph: "grid" } ]
    Row {
        anchors.fill: parent; anchors.leftMargin: 0; anchors.rightMargin: 0; anchors.topMargin: 5 * Theme.u; anchors.bottomMargin: 5 * Theme.u
        spacing: 8 * Theme.u
        Repeater {
            model: mb.modes
            delegate: KeyButton {
                objectName: "mode-" + modelData.key
                width: (mb.width - 7 * 8 * Theme.u) / 8; height: parent.height
                dark: false; active: mb.current === modelData.key; tint: mb.lit
                onClicked: mb.pick(modelData.key)
                Row { anchors.centerIn: parent; spacing: 5 * Theme.u
                    ModeGlyph { kind: modelData.glyph; size: 18 * Theme.u; ink: mb.current === modelData.key ? Theme.ink : Theme.inkSoft; anchors.verticalCenter: parent.verticalCenter }
                    Text { text: modelData.key; color: mb.current === modelData.key ? Theme.ink : Theme.inkSoft; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u; font.letterSpacing: 0.5 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                }
            }
        }
    }
}
