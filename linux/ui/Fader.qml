import QtQuick

// Vertical channel fader with a dB scale. value 0…100 (the instrument's own cubic taper: dB = 60·log10(v/100)).
Item {
    id: f
    property real value: 71
    property color tint: Theme.brass
    property real level: 0               // 0…1 meter
    property bool showMeter: true
    signal moved(real v)
    readonly property real railTop: 8 * Theme.u
    readonly property real railH: height - 16 * Theme.u
    function yOf(v) { return railTop + railH * (1 - v / 100) }
    readonly property var marks: [[100, "0"], [79.4, "-6"], [63, "-12"], [39.8, "-24"], [15.8, "-48"]]

    // scale
    Repeater {
        model: f.marks
        Item {
            y: f.yOf(modelData[0]); width: f.width
            Text { x: 0; anchors.verticalCenter: parent.verticalCenter; text: modelData[1]; color: Theme.screenFaint; font.family: Theme.mono; font.pixelSize: 8.5 * Theme.u }
            Rectangle { x: 22 * Theme.u; width: 6 * Theme.u; height: 1; color: Theme.screenFaint; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    // Machined slot and shadowed liner. The index marks position;
    // only the adjacent meter column illuminates in response to audio.
    Rectangle { id: rail; x: 33 * Theme.u; y: f.railTop; width: 8 * Theme.u; height: f.railH
        radius: 3 * Theme.u; color: "#29423E"
        Rectangle { x: Theme.u; y: 0; width: parent.width - 2 * Theme.u; height: parent.height - Theme.u
            radius: 2 * Theme.u; color: "#010A0B"
            Rectangle { x: Theme.u; y: 2 * Theme.u; width: Theme.u; height: parent.height - 4 * Theme.u; color: "#10211F" }
        }
    }
    // meter (segmented)
    Item {
        visible: f.showMeter
        x: 54 * Theme.u; y: f.railTop; width: 10 * Theme.u; height: f.railH
        Repeater {
            model: 22
            Rectangle {
                readonly property real th: (21 - index) / 22
                y: index * parent.height / 22; width: parent.width; height: parent.height / 22 - 1.5; radius: 1
                readonly property bool lit: f.level > th * 0.98 + 0.01
                color: lit ? (index < 3 ? "#F0705E" : index < 7 ? "#F2D060" : "#6FE0A8") : (index < 3 ? "#3A1C1A" : index < 7 ? "#3A331A" : "#123628")
                opacity: lit ? 0.95 : 1
            }
        }
    }
    // Ivory phenolic saddle, a coloured index insert and shallow grip ribs.
    Item {
        id: cap
        x: 22 * Theme.u; y: f.yOf(f.value) - 14 * Theme.u; width: 30 * Theme.u; height: 28 * Theme.u
        Rectangle { x: -2 * Theme.u; y: 3 * Theme.u; width: parent.width + 4 * Theme.u; height: parent.height
            radius: 3 * Theme.u; color: "#66000000"; visible: !Theme.studio }
        // studio skin: generated ivory saddle with brass edge, grip ribs and a petrol index line
        Rectangle { visible: Theme.studio; x: -1 * Theme.u; y: 6.5 * Theme.u; width: parent.width + 2 * Theme.u; height: 17 * Theme.u; radius: 4 * Theme.u; color: "#77000000" }
        Image { visible: Theme.studio; x: -1 * Theme.u; y: 4 * Theme.u; width: parent.width + 2 * Theme.u; height: 20 * Theme.u; source: "assets/skin/fader-cap.png"; mipmap: true; smooth: true }
        Rectangle { visible: !Theme.studio; anchors.fill: parent; radius: 3 * Theme.u; color: "#746A51"; border.color: "#020C0C"; border.width: Theme.u }
        Rectangle {
            visible: !Theme.studio
            x: Theme.u; y: Theme.u; width: parent.width - 2 * Theme.u; height: parent.height - 4 * Theme.u; radius: 2 * Theme.u
            gradient: Gradient {
                GradientStop { position: 0; color: "#F0E3C5" }
                GradientStop { position: 0.28; color: "#D8CBAA" }
                GradientStop { position: 0.52; color: "#E5D8B8" }
                GradientStop { position: 1; color: "#B8AA89" }
            }
            border.color: "#E9DCBD"; border.width: 0.7 * Theme.u
        }
        Repeater {
            model: Theme.studio ? [] : [6, 21]
            Rectangle { x: 5 * Theme.u; y: modelData * Theme.u; width: cap.width - 10 * Theme.u; height: Theme.u
                color: "#756C55"; opacity: 0.34 }
        }
        Rectangle { visible: !Theme.studio; x: 2 * Theme.u; y: 12 * Theme.u; width: parent.width - 4 * Theme.u; height: 4 * Theme.u
            color: Theme.darker(f.tint, 0.05); border.color: Theme.darker(f.tint, 0.45); border.width: 0.6 * Theme.u
            Rectangle { x: 0; y: 0; width: parent.width; height: Theme.u; color: Theme.lighter(f.tint, 0.5); opacity: 0.8 } }
    }
    MouseArea {
        anchors.fill: parent
        function setFrom(y, fine) { var v = Math.max(0, Math.min(100, (1 - (y - f.railTop) / f.railH) * 100)); f.moved(v) }
        property real dy: 0; property real v0: 0
        onPressed: (m) => { if (m.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) { dy = m.y; v0 = f.value } else setFrom(m.y) }
        onPositionChanged: (m) => {
            if (!pressed) return
            if (m.modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) f.moved(Math.max(0, Math.min(100, v0 + (dy - m.y) / f.railH * 100 * 0.15)))
            else setFrom(m.y)
        }
        onWheel: (w) => f.moved(Math.max(0, Math.min(100, f.value + (w.angleDelta.y > 0 ? 1 : -1))))
        onDoubleClicked: f.moved(71)
    }
}
