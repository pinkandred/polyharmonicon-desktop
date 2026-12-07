import QtQuick

// Beat/bar ruler above a sequencer grid.
Item {
    id: r
    property int cols: 16
    property int firstStep: 0
    property int beat: 4
    property int bar: 16
    property real fontSize: 10 * Theme.u
    Repeater {
        model: r.cols
        Item {
            readonly property int abs: r.firstStep + index
            x: index * r.width / r.cols; width: r.width / r.cols; height: r.height
            Text { anchors.centerIn: parent; visible: abs % r.bar === 0 || r.width / r.cols > 22 * Theme.u || abs % r.beat === 0
                text: (abs % r.bar === 0) ? (abs / r.bar + 1) + "·" + 1 : (abs % r.bar) + 1
                color: abs % r.beat === 0 ? Theme.lcd : Theme.lcdFaint
                font.family: Theme.mono; font.pixelSize: r.fontSize; font.bold: abs % r.beat === 0 }
        }
    }
}
