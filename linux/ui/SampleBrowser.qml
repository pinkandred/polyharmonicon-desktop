import QtQuick

// The sample library browser (LOAD on the sampler / granular / drum pads). It shows the instrument's own browser list —
// import a WAV, record a new sample, assign one to the pad or track — and every entry is the same action the hardware
// display offers.
Item {
    id: sb
    property var st
    readonly property var zone: st.display && st.display.zone ? st.display.zone : ({})
    readonly property bool open: zone.kind === "browser"
    signal call(string name, var args)
    visible: open
    anchors.fill: parent
    Rectangle { anchors.fill: parent; color: Theme.alpha("#020B0C", 0.68)
        MouseArea { anchors.fill: parent; onClicked: sb.call("util", ["menu"]) } }
    Rectangle {
        id: panel
        anchors.centerIn: parent; width: Math.min(parent.width * 0.5, 520 * Theme.u); height: Math.min(parent.height * 0.7, 520 * Theme.u)
        radius: 8 * Theme.u; color: "#08262A"; border.color: Theme.brass; border.width: Math.max(1.5, Theme.u * 1.5)
        Text { x: 16 * Theme.u; y: 12 * Theme.u; text: sb.zone.title || "SAMPLE BROWSER"; color: Theme.brassHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.4 * Theme.u }
        KeyButton { anchors.right: parent.right; anchors.rightMargin: 12 * Theme.u; y: 8 * Theme.u; width: 34 * Theme.u; height: 28 * Theme.u; dark: true; text: "✕"; onClicked: sb.call("util", ["menu"]) }
        ListView {
            x: 12 * Theme.u; y: 48 * Theme.u; width: parent.width - 24 * Theme.u; height: parent.height - 60 * Theme.u; clip: true
            model: sb.zone.items || []
            delegate: Rectangle {
                width: ListView.view.width; height: 30 * Theme.u; radius: 4 * Theme.u
                color: ma.containsMouse ? "#1B4746" : (modelData.sel ? "#12393B" : "transparent")
                Text { x: 10 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: modelData.label; color: Theme.screenInk; font.family: Theme.sans; font.pixelSize: 12.5 * Theme.u }
                Text { anchors.right: parent.right; anchors.rightMargin: 10 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: modelData.desc || ""; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: 11 * Theme.u }
                MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: sb.call("browserPick", [index]) }
            }
        }
    }
}
