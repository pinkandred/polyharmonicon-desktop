import QtQuick

// While a mode key is held the pad surface becomes that group's page map.
Rectangle {
    id: pj
    property var info: ({})
    property real u: 8
    signal jump(int i)
    visible: info.active === true
    color: Theme.chassisLow
    Grid {
        anchors.fill: parent; columns: 8; spacing: 8
        Repeater {
            model: 32
            Rectangle {
                readonly property var nm: (pj.info.names || [])[index]
                width: (parent.width - 7 * 8) / 8; height: (parent.height - 3 * 8) / 4
                radius: pj.u * 0.9; color: nm !== undefined ? Theme.surface : Theme.alpha(Theme.surface, 0.25)
                border.color: Theme.alpha(Theme.border, nm !== undefined && index === pj.info.cur ? 0.95 : 0.4)
                border.width: nm !== undefined && index === pj.info.cur ? 2.5 : 1
                Rectangle { anchors.fill: parent; radius: parent.radius; visible: nm !== undefined
                    color: pj.info.tint || "#3C858A"; opacity: index === pj.info.cur ? 0.72 : 0.14 }
                Text { anchors.centerIn: parent; visible: nm !== undefined; text: nm || ""; color: Theme.ink
                    font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, pj.u * 0.95)
                    width: parent.width - 6; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight }
                MouseArea { anchors.fill: parent; enabled: nm !== undefined; onPressed: pj.jump(index) }
            }
        }
    }
    MouseArea { anchors.fill: parent; z: -1 }   // swallow taps so nothing underneath sounds
}
