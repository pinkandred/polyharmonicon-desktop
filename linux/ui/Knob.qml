import QtQuick

// Shallow dimensional knob. value 0…1. Drag vertically (Shift/Ctrl = fine), wheel = fine, double-click = reset.
Item {
    id: k
    property real value: 0
    property real defaultValue: 0.5
    property color tint: Theme.brass
    property string label: ""
    property string readout: ""
    property real dial: 34 * Theme.u
    property bool bipolar: false
    property bool showLabels: true
    property color labelColor: Theme.screenDim
    property color readoutColor: Theme.screenInk
    property bool instrument: false
    property bool fitLabels: false
    property bool physical: false
    property color capColor: tint
    signal moved(real v)
    signal released()
    signal pressedKnob()
    implicitWidth: Math.max(dial, 44 * Theme.u); implicitHeight: dial + (showLabels ? 28 * Theme.u : 0)
    readonly property real ang: (-135 + Math.max(0, Math.min(1, value)) * 270) * Math.PI / 180

    EncoderKnob { width: k.dial; height: k.dial; anchors.horizontalCenter: parent.horizontalCenter; value: k.value; tint: k.tint; dragging: knobMouse.pressed }
    Text { visible: k.showLabels; y: k.dial + 2 * Theme.u; width: parent.width; horizontalAlignment: Text.AlignHCenter
        text: k.label; color: k.labelColor; font.family: Theme.narrow; font.bold: k.instrument; font.pixelSize: (k.instrument ? 10.5 : 9) * Theme.u; elide: k.fitLabels ? Text.ElideRight : Text.ElideNone; font.letterSpacing: 0.6; font.capitalization: Font.AllUppercase
        fontSizeMode: k.fitLabels ? Text.HorizontalFit : Text.FixedSize; minimumPixelSize: 7 * Theme.u }
    Text { visible: k.showLabels; y: k.dial + 13 * Theme.u; width: parent.width; horizontalAlignment: Text.AlignHCenter
        text: k.readout; color: k.readoutColor; font.family: Theme.mono; font.bold: k.instrument; font.pixelSize: (k.instrument ? 11 : 9.5) * Theme.u; elide: k.fitLabels ? Text.ElideRight : Text.ElideNone }

    MouseArea {
        id: knobMouse
        preventStealing: k.instrument
        anchors.fill: parent
        property real startY: 0; property real startV: 0
        onPressed: (m) => { startY = m.y; startV = k.value; k.pressedKnob() }
        onPositionChanged: (m) => {
            if (!pressed) return
            var fine = (m.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) ? 0.15 : 1.0
            var v = Math.max(0, Math.min(1, startV + (startY - m.y) / (150 * Theme.u) * fine))
            k.moved(v)
        }
        onReleased: k.released()
        onDoubleClicked: k.moved(k.defaultValue)
        onWheel: (w) => k.moved(Math.max(0, Math.min(1, k.value + (w.angleDelta.y > 0 ? 0.01 : -0.01))))
    }
}
