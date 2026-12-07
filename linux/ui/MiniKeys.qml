import QtQuick

// A two-octave keyboard that shows the scale (tones lit, key note ivory). Press a key to hear it (on the selected track).
Item {
    id: k
    property int root: 0
    property var tones: []
    property var keyNames: []
    signal down(int semisAboveRoot)
    signal up()
    property int pressedKey: -1
    readonly property var whites: [0, 2, 4, 5, 7, 9, 11]
    readonly property var blackAt: ({ 1: 0.7, 3: 1.7, 6: 3.7, 8: 4.7, 10: 5.7 })
    readonly property real ww: width / 14
    component Key: Item {
        id: key
        property int midi: 0                // 0…23 keyboard position
        property bool black: false
        property int pc: midi % 12
        readonly property bool inScale: k.tones.indexOf(pc) >= 0
        readonly property bool isRoot: pc === k.root
        readonly property color material: key.isRoot ? Theme.creamHi : (key.black ? (key.inScale ? Theme.mix(Theme.track[4], "#0B1F21", 0.35) : "#0B1F21") : (key.inScale ? Theme.mix(Theme.track[3], "#EFE6C8", 0.62) : "#D8D2B8"))
        Rectangle { anchors.fill: parent; radius: 2 * Theme.u
            gradient: Gradient { GradientStop { position: 0; color: Theme.lighter(key.material, 0.1) } GradientStop { position: 0.88; color: key.material } GradientStop { position: 1; color: Theme.darker(key.material, 0.24) } }
            border.color: "#061516"; border.width: 1; opacity: k.pressedKey === key.midi ? 0.7 : 1 }
        // scale-tone lamp
        Rectangle { visible: key.inScale || key.isRoot; width: 8 * Theme.u; height: width; radius: width / 2
            x: (parent.width - width) / 2; y: key.black ? parent.height - 13 * Theme.u : parent.height * 0.66
            color: key.isRoot ? "#FFF3C4" : Theme.strip[(key.pc * 7) % 8]; border.color: "#061516"; border.width: 0.8 * Theme.u
            Rectangle { anchors.centerIn: parent; width: parent.width + 6 * Theme.u; height: width; radius: width / 2; z: -1; color: Theme.alpha(parent.color, 0.30) } }
        Text { visible: !key.black && (key.inScale || key.isRoot); anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 4 * Theme.u
            text: k.keyNames[key.pc]; color: "#1B241F"; font.family: Theme.sans; font.bold: key.isRoot; font.pixelSize: 9.5 * Theme.u }
        MouseArea { anchors.fill: parent
            onPressed: { k.pressedKey = key.midi; k.down(key.midi - k.root) }
            onReleased: { k.pressedKey = -1; k.up() } onCanceled: { k.pressedKey = -1; k.up() } }
    }
    Repeater { model: 14
        Key { midi: Math.floor(index / 7) * 12 + k.whites[index % 7]; x: index * k.ww; width: k.ww - 1; height: k.height } }
    Repeater { model: [1, 3, 6, 8, 10, 13, 15, 18, 20, 22]
        Key { midi: modelData; black: true; x: (Math.floor(modelData / 12) * 7 + k.blackAt[modelData % 12]) * k.ww + k.ww * 0.15; width: k.ww * 0.7; height: k.height * 0.62 } }
}
